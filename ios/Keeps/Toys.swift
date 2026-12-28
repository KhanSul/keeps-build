import AVFoundation
import SwiftUI

/// The things to play with that are not music players: water out of the speaker, a song with effects, two songs at once, a finger pad.
/// They have an engine of their own, so nothing here can upset the music. Music pauses for them.
@MainActor @Observable
final class Toys {
    static let shared = Toys()
    /// Seconds of water sound left.
    private(set) var left: Int?
    private(set) var spinning = false
    private(set) var problem: String?
    let decks = [Deck(), Deck()]
    /// 0 is all the first song, 1 all the second.
    var mix = 0.5 { didSet { blend() } }
    /// One song circles around the head.
    var circling = false

    @ObservationIgnored private let engine = AVAudioEngine()
    @ObservationIgnored private let voice = Voice()
    @ObservationIgnored private var clock: Task<Void, Never>?
    @ObservationIgnored private var pair = false

    private init() {
        let source = Self.source(voice)
        engine.attach(source)
        engine.connect(source, to: engine.mainMixerNode, format: AVAudioFormat(standardFormatWithSampleRate: Voice.rate, channels: 1))
        for d in decks { d.attach(engine) }
        let n = NotificationCenter.default
        n.addObserver(forName: AVAudioSession.interruptionNotification, object: nil, queue: .main) { [weak self] _ in MainActor.assumeIsolated { self?.quiet() } }
        // Headphones can come without the engine noticing, and this sound is not for ears.
        n.addObserver(forName: AVAudioSession.routeChangeNotification, object: nil, queue: .main) { [weak self] _ in MainActor.assumeIsolated {
            if let self, self.left != nil, !Self.speaker { self.quiet(); self.problem = Self.unplug }
        } }
        n.addObserver(forName: .AVAudioEngineConfigurationChange, object: engine, queue: .main) { [weak self] _ in MainActor.assumeIsolated { self?.changed() } }
    }

    private static let unplug = "Disconnect your headphones first. This sound is only for the speaker."
    /// The sound comes from the iPhone itself, not from headphones or a speaker elsewhere.
    static var speaker: Bool { AVAudioSession.sharedInstance().currentRoute.outputs.allSatisfy { $0.portType == .builtInSpeaker } }

    private func begin() -> Bool {
        quiet(); Player.shared.pause(); problem = nil
        do {
            try AVAudioSession.sharedInstance().setCategory(.playback, mode: .default)
            try AVAudioSession.sharedInstance().setActive(true)
            engine.prepare(); try engine.start(); return true
        } catch { problem = "Another app is using the sound."; return false }
    }

    /// Ends whatever sounds.
    func quiet() {
        problem = nil
        guard engine.isRunning || clock != nil || spinning || left != nil else { return }
        clock?.cancel(); clock = nil; left = nil; spinning = false; voice.level = 0; voice.water = false
        decks.forEach { $0.pause() }
        engine.stop()
    }

    /// Headphones came or went. Songs go on, but the water sound must never land in someone's ears.
    private func changed() {
        guard !engine.isRunning, left != nil || spinning else { return }
        engine.connect(engine.mainMixerNode, to: engine.outputNode, format: nil)
        guard left == nil || Self.speaker, (try? engine.start()) != nil else { quiet(); return }
        if spinning { for d in decks where d.track != nil { d.play() } }
    }

    // MARK: Water

    func water() {
        guard begin() else { return }
        guard Self.speaker else { quiet(); problem = Self.unplug; return }
        left = Water.seconds; voice.water = true
        clock = Task { [weak self] in
            while let n = self?.left, n > 0 {
                try? await Task.sleep(for: .seconds(1))
                guard !Task.isCancelled else { return }
                self?.left = n - 1
            }
            self?.quiet()
        }
    }

    // MARK: Finger pad

    func touch(_ x: Double, _ y: Double) {
        if !engine.isRunning, !begin() { return }
        voice.hz = Pad.hz(x); voice.level = 0.15 + 0.6 * min(1, max(0, 1 - y))
    }
    func lift() { voice.level = 0 }

    // MARK: Songs

    /// Plays the first deck, or both together.
    func spin(both: Bool) {
        guard begin() else { return }
        pair = both; blend(); spinning = true
        for (i, d) in decks.enumerated() where i == 0 || both { d.play() }
        clock = Task { [weak self] in
            var t = 0.0
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(40)); t += 0.04
                guard let self else { return }
                decks[0].out.pan = circling && !pair ? Float(sin(t * 0.8)) : 0
            }
        }
    }

    func choose(_ t: Track, _ deck: Int) {
        let go = spinning, both = pair
        quiet()
        do { try decks[deck].open(t, engine) } catch { problem = "\(t.title) could not be opened."; return }
        if go { spin(both: both) }
    }

    private func blend() {
        // Equal power, so the middle is not quieter than the ends.
        decks[0].out.outputVolume = pair ? Float(cos(mix * .pi / 2)) : 1
        decks[1].out.outputVolume = pair ? Float(sin(mix * .pi / 2)) : 0
    }

    /// Made here, away from the main actor, because the sound thread calls it.
    private nonisolated static func source(_ v: Voice) -> AVAudioSourceNode {
        AVAudioSourceNode(format: AVAudioFormat(standardFormatWithSampleRate: Voice.rate, channels: 1)!) { _, _, frames, list in
            for b in UnsafeMutableAudioBufferListPointer(list) { if let p = b.mData?.assumingMemoryBound(to: Float.self) { v.fill(p, Int(frames)) } }
            return noErr
        }
    }
}

/// A plain tone. Pitch and loudness glide, so nothing clicks. Written by the main thread and read by the sound thread, one number at a time.
private final class Voice: @unchecked Sendable {
    static let rate = 44100.0
    var hz = 440.0, level = 0.0, water = false
    private var phase = 0.0, nowHz = 440.0, nowLevel = 0.0, time = 0.0
    func fill(_ p: UnsafeMutablePointer<Float>, _ n: Int) {
        let water = water
        if !water { time = 0 }
        for i in 0..<n {
            var want = (hz: hz, level: level)
            if water { want = Water.tone(time); time += 1 / Self.rate }
            nowHz += (want.hz - nowHz) * 0.004; nowLevel += (want.level - nowLevel) * 0.002
            phase += nowHz / Self.rate; if phase >= 1 { phase -= 1 }
            p[i] = Float(sin(phase * 2 * .pi) * nowLevel)
        }
    }
}

/// One song on the toys' engine, going round, with its speed and effects.
@MainActor @Observable
final class Deck {
    private(set) var track: Track?
    /// Like a record: faster is also higher.
    var speed = 1.0 { didSet { tape.rate = Float(speed) } }
    /// Room, 0 to 100, and whether it sounds from under water.
    var room = 0.0 { didSet { reverb.wetDryMix = Float(room) } }
    var under = false { didSet { filter.bypass = !under } }
    @ObservationIgnored let out = AVAudioMixerNode()
    @ObservationIgnored private let node = AVAudioPlayerNode()
    @ObservationIgnored private let tape = AVAudioUnitVarispeed()
    @ObservationIgnored private let filter = AVAudioUnitEQ(numberOfBands: 1)
    @ObservationIgnored private let reverb = AVAudioUnitReverb()
    @ObservationIgnored private var file: AVAudioFile?
    @ObservationIgnored private var from: AVAudioFramePosition = 0
    @ObservationIgnored private var ticket = 0

    func attach(_ e: AVAudioEngine) {
        for n in [node, tape, filter, reverb, out] { e.attach(n) }
        filter.bands[0].filterType = .lowPass; filter.bands[0].frequency = 480; filter.bands[0].bypass = false; filter.bypass = true
        reverb.loadFactoryPreset(.largeHall2); reverb.wetDryMix = 0
        join(e, AVAudioFormat(standardFormatWithSampleRate: 44100, channels: 2)!)
    }
    private func join(_ e: AVAudioEngine, _ f: AVAudioFormat) {
        e.connect(node, to: tape, format: f); e.connect(tape, to: filter, format: f); e.connect(filter, to: reverb, format: f); e.connect(reverb, to: out, format: f)
        e.connect(out, to: e.mainMixerNode, format: AVAudioFormat(standardFormatWithSampleRate: f.sampleRate, channels: 2))
    }

    func open(_ t: Track, _ e: AVAudioEngine) throws {
        let f = try AVAudioFile(forReading: Files.audio(t))
        ticket += 1; node.stop(); file = f; from = 0; track = t
        join(e, f.processingFormat)
    }

    private var place: AVAudioFramePosition {
        guard let n = node.lastRenderTime, let p = node.playerTime(forNodeTime: n) else { return from }
        return from + max(0, p.sampleTime)
    }

    func play() {
        guard let file, file.length > 0 else { return }
        if from >= file.length { from = 0 }
        ticket += 1; let mine = ticket
        node.stop()
        node.scheduleSegment(file, startingFrame: from, frameCount: AVAudioFrameCount(file.length - from), at: nil, completionCallbackType: .dataPlayedBack) { @Sendable [weak self] _ in
            DispatchQueue.main.async { [weak self] in MainActor.assumeIsolated {
                guard let self, self.ticket == mine else { return }
                self.from = 0; self.play()   // round again
            } }
        }
        node.play()
    }
    func pause() { let at = place; ticket += 1; node.stop(); from = at }
    /// Moves within the song, to bring two songs together.
    func skip(_ seconds: Double, _ going: Bool) {
        guard let file else { return }
        let at = place + AVAudioFramePosition(seconds * file.processingFormat.sampleRate)
        ticket += 1; node.stop(); from = min(max(0, at), max(0, file.length - 1))
        if going { play() }
    }
}
