import AVFoundation
import Observation

/// What plays a song's file: the plain player, or the equalizer when a sound setting is on.
@MainActor protocol Sounding: AnyObject {
    var currentTime: Double { get set }
    var duration: Double { get }
    var onEnd: (() -> Void)? { get set }
    func play() -> Bool
    func pause()
    func stop()
}

@MainActor
final class FileSound: NSObject, Sounding, AVAudioPlayerDelegate {
    private let player: AVAudioPlayer
    var onEnd: (() -> Void)?
    var currentTime: Double { get { player.currentTime } set { player.currentTime = newValue } }
    var duration: Double { player.duration }

    init(_ url: URL) throws {
        player = try AVAudioPlayer(contentsOf: url)
        super.init()
        player.delegate = self; player.prepareToPlay()
    }
    func play() -> Bool { player.play() }
    func pause() { player.pause() }
    func stop() { player.stop() }
    nonisolated func audioPlayerDidFinishPlaying(_ p: AVAudioPlayer, successfully ok: Bool) { Task { @MainActor in self.onEnd?() } }
}

/// A song straight from YouTube, heard while it arrives and never stored.
/// shortcut: without the equalizer, which needs a file. Saving the song brings it.
@MainActor
final class StreamSound: Sounding {
    private let player: AVPlayer
    let duration: Double
    var onEnd: (() -> Void)?
    /// The stream stopped for good before its end.
    var onBreak: (() -> Void)?
    /// Where it is going, until it is there.
    private var aim: Double?
    private var watches: [any NSObjectProtocol] = []

    /// Nil when it does not start.
    init?(_ url: URL, _ seconds: Double) async {
        let item = AVPlayerItem(url: url)
        player = AVPlayer(playerItem: item); duration = seconds
        guard await Self.ready(item) else { return nil }
        let n = NotificationCenter.default
        watches = [
            n.addObserver(forName: AVPlayerItem.didPlayToEndTimeNotification, object: item, queue: .main) { [weak self] _ in MainActor.assumeIsolated { self?.onEnd?() } },
            n.addObserver(forName: AVPlayerItem.failedToPlayToEndTimeNotification, object: item, queue: .main) { [weak self] _ in MainActor.assumeIsolated { self?.onBreak?() } },
        ]
    }
    static func ready(_ item: AVPlayerItem) async -> Bool {
        for _ in 0..<400 where item.status == .unknown { try? await Task.sleep(for: .milliseconds(50)); if Task.isCancelled { return false } }
        return item.status == .readyToPlay
    }
    /// Asked to play, but nothing has arrived to be heard yet.
    var waiting: Bool { player.timeControlStatus == .waitingToPlayAtSpecifiedRate }
    var broken: Bool { player.currentItem?.status == .failed }
    var currentTime: Double {
        get { aim ?? player.currentTime().seconds }
        set {
            aim = newValue
            player.seek(to: CMTime(seconds: newValue, preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: .zero) { @Sendable [weak self] done in
                Task { @MainActor in if done { self?.aim = nil } }
            }
        }
    }
    func play() -> Bool { guard !broken else { return false }; player.play(); return true }
    func pause() { player.pause() }
    func stop() { player.pause(); player.replaceCurrentItem(with: nil); watches.forEach(NotificationCenter.default.removeObserver); watches = [] }
}

/// The song through twenty bands: ten for the headphones, ten for taste. `stop` ends it for good.
@MainActor
final class EngineSound: Sounding {
    private let engine = AVAudioEngine(), node = AVAudioPlayerNode(), eq = AVAudioUnitEQ(numberOfBands: 20)
    private let file: AVAudioFile
    /// The node counts from where it was last started, not from the start of the song.
    private var start: AVAudioFramePosition = 0
    /// Stopping the node also calls the completion of what was scheduled. The ticket tells those from a real end.
    private var ticket = 0
    private var last = 0.0, scheduled = false, going = false
    private var watch: (any NSObjectProtocol)?
    var onEnd: (() -> Void)?
    /// Set while new hardware settles, when the song is still to go on.
    private var resume: Task<Void, Never>?

    init(_ url: URL, _ bands: [Tones.Band]) throws {
        file = try AVAudioFile(forReading: url)
        engine.attach(node); engine.attach(eq); connect(); set(bands)
        watch = NotificationCenter.default.addObserver(forName: .AVAudioEngineConfigurationChange, object: engine, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.rebuild() }
        }
        schedule(0)
    }

    private var rate: Double { file.processingFormat.sampleRate }
    var duration: Double { Double(file.length) / rate }

    func set(_ bands: [Tones.Band]) {
        for (i, e) in eq.bands.enumerated() {
            guard i < bands.count else { e.bypass = true; continue }
            let b = bands[i]
            e.filterType = b.kind == .low ? .lowShelf : b.kind == .high ? .highShelf : .parametric
            e.frequency = Float(b.hz); e.gain = Float(b.db)
            e.bandwidth = Float(2 / log(2.0) * asinh(0.5 / b.q))   // octaves, from Q
            e.bypass = false
        }
        eq.globalGain = Float(Tones.preamp(bands))
    }

    private func connect() {
        engine.connect(node, to: eq, format: file.processingFormat)
        engine.connect(eq, to: engine.mainMixerNode, format: file.processingFormat)
    }

    private func schedule(_ seconds: Double) {
        ticket += 1; let mine = ticket
        node.stop()
        start = min(max(0, AVAudioFramePosition(seconds * rate)), file.length); last = Double(start) / rate
        let left = file.length - start
        scheduled = left > 0
        guard scheduled else { return }
        node.scheduleSegment(file, startingFrame: start, frameCount: AVAudioFrameCount(left), at: nil, completionCallbackType: .dataPlayedBack) { @Sendable [weak self] _ in
            DispatchQueue.main.async { [weak self] in MainActor.assumeIsolated { self?.finished(mine) } }
        }
    }

    private func finished(_ mine: Int) {
        // Not an end when the system stopped the engine under us.
        guard ticket == mine, going, engine.isRunning, node.isPlaying else { return }
        last = duration; going = false; scheduled = false; onEnd?()
    }

    var currentTime: Double {
        get {
            if going, engine.isRunning, let n = node.lastRenderTime, let p = node.playerTime(forNodeTime: n) {
                last = min(duration, max(0, Double(start) / rate + Double(p.sampleTime) / p.sampleRate))
            }
            return last
        }
        set { let was = going; schedule(newValue); if was { _ = play() } }
    }

    func play() -> Bool {
        resume?.cancel(); resume = nil
        if !scheduled { schedule(last < duration - 0.05 ? last : 0) }
        guard scheduled else { return false }
        if !engine.isRunning { engine.prepare(); do { try engine.start() } catch { return false } }
        node.play(); going = true
        return true
    }

    func pause() {
        resume?.cancel(); resume = nil
        _ = currentTime   // remembered before the node forgets it
        going = false; ticket += 1; node.stop(); scheduled = false; engine.pause()
    }

    func stop() {
        pause(); engine.stop()
        if let watch { NotificationCenter.default.removeObserver(watch) }
        watch = nil
    }

    /// New hardware, such as AirPods, stops the engine. It goes on from the same place.
    private func rebuild() {
        let was = going || resume != nil
        pause(); connect()
        engine.connect(engine.mainMixerNode, to: engine.outputNode, format: nil)
        guard was else { return }
        // A moment later, so that pulling headphones out can pause first and nothing comes from the speaker.
        resume = Task {
            try? await Task.sleep(for: .milliseconds(300))
            guard !Task.isCancelled else { return }
            resume = nil
            if !play() { Player.shared.pause() }
        }
    }
}

/// The sound settings, and what Auto has learned about each song.
@MainActor @Observable
final class Sound {
    static let shared = Sound()
    /// "flat", "auto", "own" or the name of a preset.
    var choice = UserDefaults.standard.string(forKey: "sound") ?? "flat" { didSet { UserDefaults.standard.set(choice, forKey: "sound"); Player.shared.tune() } }
    var headphones = UserDefaults.standard.string(forKey: "headphones") ?? "none" { didSet { UserDefaults.standard.set(headphones, forKey: "headphones"); Player.shared.tune() } }
    private(set) var own = (UserDefaults.standard.array(forKey: "own") as? [Double]).flatMap { $0.count == 10 ? $0 : nil } ?? Tones.flat { didSet { UserDefaults.standard.set(own, forKey: "own"); Player.shared.tune() } }
    /// The preset for each song Auto has looked at, by track id.
    private(set) var genres: [String: String] = [:]
    @ObservationIgnored private var asking: Set<String> = []
    @ObservationIgnored private let file = Files.base.appending(path: "genres.json")

    private init() {
        genres = (try? JSONDecoder().decode([String: String].self, from: Data(contentsOf: file))) ?? [:]
    }

    var on: Bool { choice != "flat" || headphones != "none" }
    /// The ten gains heard now, without the headphone curve.
    var taste: [Double] {
        if choice == "own" { return own }
        if choice == "auto" { return Tones.gains(Player.shared.current.flatMap { genres[$0] } ?? "flat") }
        return Tones.gains(choice)
    }
    var bands: [Tones.Band] { Tones.headphones(headphones) + Tones.bands(taste) }

    /// A moved slider makes the curve on screen the person's own.
    func move(_ band: Int, to db: Double) {
        var g = taste
        guard g[band] != db else { return }
        g[band] = db; own = g
        if choice != "own" { choice = "own" }
    }

    /// Auto finds a song's preset once. Playing never waits for it.
    func learn(_ t: Track) {
        guard choice == "auto", genres[t.id] == nil, !asking.contains(t.id) else { return }
        if let p = Tones.preset(words: t.title + " " + t.artist) { keep(p, t.id); return }
        asking.insert(t.id)
        Task {
            let genre = await Self.genre(t)
            asking.remove(t.id)
            if let genre { keep(Tones.preset(genre: genre), t.id) }
        }
    }

    private func keep(_ preset: String, _ id: String) {
        genres[id] = preset
        try? JSONEncoder().encode(genres).write(to: file, options: .atomic)
        if Player.shared.current == id { Player.shared.tune() }
    }

    /// Apple's song search. Nil when it could not be asked, empty when it has no song by this artist.
    private static func genre(_ t: Track) async -> String? {
        struct Found: Decodable { struct Song: Decodable { var artistName: String; var primaryGenreName: String? }; var results: [Song] }
        var parts = URLComponents(string: "https://itunes.apple.com/search")!
        parts.queryItems = [URLQueryItem(name: "term", value: "\(t.artist) \(t.title)"), URLQueryItem(name: "entity", value: "song"), URLQueryItem(name: "limit", value: "3")]
        guard let url = parts.url, let answer = try? await URLSession.shared.data(from: url), (answer.1 as? HTTPURLResponse)?.statusCode == 200,
              let found = try? JSONDecoder().decode(Found.self, from: answer.0) else { return nil }
        let match = found.results.first { Artists.matches($0.artistName, Artists.key(Artists.first(t.artist))) || Artists.matches(t.artist, Artists.key($0.artistName)) }
        return match?.primaryGenreName ?? ""
    }
}
