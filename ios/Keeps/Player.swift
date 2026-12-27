import AVFoundation
import MediaPlayer
import Observation
import UIKit

@MainActor @Observable
final class Player: NSObject, AVAudioPlayerDelegate {
    static let shared = Player()
    enum Repeat: Int { case off, all, one }

    private(set) var queue: [String] = []
    private(set) var index = 0
    private(set) var playing = false
    private(set) var loading = false
    private(set) var time: Double = 0
    var shuffled = false
    var repeating = Repeat.off
    var current: String? { queue.indices.contains(index) ? queue[index] : nil }
    /// Set while the song's video plays in place of its audio file.
    private(set) var film: AVPlayer?
    /// Videos are shown in place of covers, for songs that have one saved.
    private(set) var watching = false
    /// The big player is up.
    var open = false
    var duration: Double { film != nil ? filmLength : audio?.duration ?? current.flatMap { Library.shared.track($0)?.duration } ?? 0 }
    /// Places in the queue in the order they come: after this song, then from the start again.
    var coming: (next: Range<Int>, again: Range<Int>) { queue.isEmpty ? (0..<0, 0..<0) : (index + 1..<queue.count, 0..<index) }

    @ObservationIgnored private var audio: AVAudioPlayer?
    @ObservationIgnored private var filmLength = 0.0
    @ObservationIgnored private var original: [String] = []
    @ObservationIgnored private var timer: Timer?
    @ObservationIgnored private var counted = false
    @ObservationIgnored private var request = 0
    /// The song being heard, for how long, and how much of that is written down.
    @ObservationIgnored private var hearing: Track?
    @ObservationIgnored private var heard = 0.0
    @ObservationIgnored private var noted = 0.0
    @ObservationIgnored private var resumeAfterCall = false

    private override init() {
        super.init()
        let d = UserDefaults.standard
        queue = d.stringArray(forKey: "queue") ?? []
        original = queue
        index = d.integer(forKey: "queueIndex")
        time = d.double(forKey: "queueTime")
        if !queue.indices.contains(index) { queue = []; index = 0; time = 0 }
        commands()
        let n = NotificationCenter.default
        n.addObserver(forName: AVAudioSession.interruptionNotification, object: nil, queue: .main) { [weak self] note in
            let type = note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt
            let options = note.userInfo?[AVAudioSessionInterruptionOptionKey] as? UInt ?? 0
            MainActor.assumeIsolated {
                guard let self else { return }
                if type == AVAudioSession.InterruptionType.began.rawValue { self.resumeAfterCall = self.playing; self.pause() }
                else if self.resumeAfterCall, AVAudioSession.InterruptionOptions(rawValue: options).contains(.shouldResume) { self.play() }
            }
        }
        n.addObserver(forName: AVPlayerItem.didPlayToEndTimeNotification, object: nil, queue: .main) { [weak self] note in
            let item = note.object as? AVPlayerItem
            MainActor.assumeIsolated { if let self, let item, item === self.film?.currentItem { self.ended() } }
        }
        n.addObserver(forName: AVAudioSession.routeChangeNotification, object: nil, queue: .main) { [weak self] note in
            let why = note.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt
            // Headphones came out: go quiet, as every music app does.
            if why == AVAudioSession.RouteChangeReason.oldDeviceUnavailable.rawValue { MainActor.assumeIsolated { self?.pause() } }
        }
    }

    // MARK: Choosing what plays

    func play(_ ids: [String], from id: String? = nil, shuffle: Bool? = nil) {
        guard !ids.isEmpty else { return }
        if let shuffle { shuffled = shuffle }
        original = ids
        let first = id ?? (shuffled ? ids.randomElement()! : ids[0])
        if shuffled { queue = [first] + ids.filter { $0 != first }.shuffled(); index = 0 }
        else { queue = ids; index = ids.firstIndex(of: first) ?? 0 }
        Task { await load(autoplay: true) }
    }

    /// Goes from cover to video or back, at the same moment of the song. A video that is not here is saved first, while the song plays on.
    func watch(_ on: Bool) {
        watching = on
        guard let id = current, let t = Library.shared.track(id) else { return }
        if on, !Videos.shared.here.contains(id) { Videos.shared.save(t); return }
        let go = playing || loading, at = time
        if on != (film != nil) { Task { await load(autoplay: go, at: at) } }
    }

    /// Plays a song's video in the big player.
    func watch(_ t: Track, among ids: [String]) {
        watching = true; open = true
        play(ids, from: t.id)
        if !Videos.shared.here.contains(t.id) { Videos.shared.save(t) }
    }

    func playNext(_ id: String) {
        if queue.isEmpty { play([id]); return }
        queue.insert(id, at: index + 1); original.append(id)
        Library.shared.say("Plays next"); store()
    }

    func jump(to position: Int) { guard queue.indices.contains(position) else { return }; index = position; Task { await load(autoplay: true) } }

    func toggleShuffle() {
        shuffled.toggle()
        guard let c = current else { return }
        if shuffled { queue = [c] + original.filter { $0 != c }.shuffled(); index = 0 }
        else { queue = original; index = original.firstIndex(of: c) ?? 0 }
        store()
    }

    func forget(_ id: String) {
        if current == id { stop() }
        let c = current
        queue.removeAll { $0 == id }; original.removeAll { $0 == id }
        index = c.flatMap { queue.firstIndex(of: $0) } ?? 0
        store()
    }

    // MARK: Transport

    func toggle() { playing ? pause() : play() }

    func play() {
        guard film != nil || audio != nil else { Task { await load(autoplay: true, at: time) }; return }
        do {
            try AVAudioSession.sharedInstance().setCategory(.playback, mode: .default)
            try AVAudioSession.sharedInstance().setActive(true)
        } catch { Library.shared.say("Another app is using the sound"); return }
        if let film { film.play(); playing = true } else { playing = audio?.play() ?? false }
        tick(); startTimer(); info()
    }

    /// Writes down what was heard since the last time. Half a minute in total makes it a play, once.
    private func note() {
        if let t = hearing, heard - noted >= 5 {
            Listening.shared.add(Listen(at: Date().timeIntervalSince1970, s: Int(heard - noted), t: t.title, a: t.artist, p: noted < 30 && heard >= 30)); noted = heard
        }
    }
    private func fresh(_ t: Track?) { note(); hearing = t; heard = 0; noted = 0; counted = false }

    func pause() { note(); audio?.pause(); film?.pause(); playing = false; timer?.invalidate(); tick(); info(); store() }

    private func close() { audio?.stop(); audio = nil; film?.pause(); film = nil }

    func stop() { fresh(nil); close(); playing = false; loading = false; time = 0; timer?.invalidate(); info() }

    /// Closes the file of a paused song, so it can be deleted. Playing again fetches it and goes on from the same place.
    func letGo() { close(); loading = false; store() }

    func seek(_ t: Double) {
        time = min(max(0, t), max(0, duration - 0.3)); audio?.currentTime = time
        film?.seek(to: CMTime(seconds: time, preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: .zero); info(); store()
    }

    func next(byHand: Bool = true) {
        guard !queue.isEmpty else { return }
        if index + 1 < queue.count { index += 1 }
        else if repeating == .all || byHand { index = 0; if queue.count == 1 && !byHand { seek(0) } }
        else { pause(); seek(0); return }
        Task { await load(autoplay: true) }
    }

    func previous() {
        if time > 4 || index == 0 { seek(0) } else { index -= 1; Task { await load(autoplay: true) } }
    }

    // MARK: Loading

    /// Plays the current song, fetching it from YouTube when it is not on the phone. Skips past songs it cannot reach.
    private func load(autoplay: Bool, at start: Double = 0) async {
        request += 1; let mine = request
        note()
        close(); time = start; playing = false
        let hold = UIApplication.shared.beginBackgroundTask()
        defer { UIApplication.shared.endBackgroundTask(hold) }
        var skipped = 0
        while let id = current, let t = Library.shared.track(id) {
            let video = watching && Videos.shared.here.contains(id)
            if !video, !Library.shared.isHere(id) {
                loading = true; info()
                let ok = await Library.shared.ensureHere(id)
                guard mine == request else { return }
                loading = false
                if !ok {
                    skipped += 1
                    if skipped >= queue.count || !queue.contains(where: { Library.shared.isHere($0) }) {
                        Library.shared.say(Library.shared.offline ? "This song is not downloaded, and there is no internet" : Library.shared.lastProblem); info(); return
                    }
                    index = (index + 1) % queue.count; time = 0; continue
                }
            }
            do {
                if video {
                    let asset = AVURLAsset(url: Videos.file(id)), length = try await asset.load(.duration).seconds
                    let f = AVPlayer(playerItem: AVPlayerItem(asset: asset))
                    f.audiovisualBackgroundPlaybackPolicy = .continuesIfPossible   // the sound goes on with the screen locked
                    // Video and song differ in length. Past the end of the other one, it starts over.
                    if start > 0, start < length - 1, skipped == 0 { await f.seek(to: CMTime(seconds: start, preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: .zero) }
                    guard mine == request else { return }
                    filmLength = length; film = f
                } else {
                    let a = try AVAudioPlayer(contentsOf: Files.audio(t))
                    a.delegate = self; a.prepareToPlay()
                    if start > 0, start < a.duration - 1, skipped == 0 { a.currentTime = start }
                    audio = a
                }
                if hearing?.id != t.id || start == 0 { fresh(t) }
            } catch {
                guard mine == request else { return }
                Library.shared.say("\(t.title) could not be played")
                skipped += 1
                if skipped >= queue.count { return }
                index = (index + 1) % queue.count; time = 0; continue
            }
            if skipped > 0 { Library.shared.say(skipped == 1 ? "Skipped a song that could not be downloaded" : "Skipped \(skipped) songs that could not be downloaded") }
            if autoplay { play() }
            store()
            // Have the next song ready before this one ends, so playback carries on with the screen locked.
            if queue.indices.contains(index + 1) { let next = queue[index + 1]; Task { _ = await Library.shared.ensureHere(next) } }
            return
        }
        info()
    }

    nonisolated func audioPlayerDidFinishPlaying(_ p: AVAudioPlayer, successfully ok: Bool) {
        Task { @MainActor in
            guard p === self.audio else { return }
            self.ended()
        }
    }

    private func ended() { if repeating == .one { fresh(hearing); seek(0); play() } else { next(byHand: false) } }

    private func startTimer() {
        timer?.invalidate()
        let t = Timer(timeInterval: 0.5, repeats: true) { [weak self] _ in MainActor.assumeIsolated { if let self { if self.playing { self.heard += 0.5 }; self.tick() } } }
        RunLoop.main.add(t, forMode: .common); timer = t
    }

    private func tick() {
        guard let now = film?.currentTime().seconds ?? audio?.currentTime, now.isFinite else { return }
        time = now
        // Half a song, or half a minute, counts as listening to it.
        if playing, !counted, time > min(30, duration / 2), let c = current { counted = true; Library.shared.played(c) }
        if playing, Int(time) % 10 == 0 { store() }
    }

    private func store() {
        let d = UserDefaults.standard
        d.set(queue, forKey: "queue"); d.set(index, forKey: "queueIndex"); d.set(time, forKey: "queueTime")
    }

    // MARK: Lock screen and headphones

    private func info() {
        let c = MPNowPlayingInfoCenter.default()
        guard let id = current, let t = Library.shared.track(id) else { c.nowPlayingInfo = nil; return }
        var i: [String: Any] = [MPMediaItemPropertyTitle: t.title, MPMediaItemPropertyArtist: t.artist,
            MPMediaItemPropertyPlaybackDuration: duration, MPNowPlayingInfoPropertyElapsedPlaybackTime: time,
            MPNowPlayingInfoPropertyPlaybackRate: playing ? 1.0 : 0.0]
        if let img = Covers.image(id) { i[MPMediaItemPropertyArtwork] = Self.artwork(img) }
        c.nowPlayingInfo = i
    }

    /// The system calls this closure on its own thread, so it must not belong to the main actor.
    private nonisolated static func artwork(_ img: UIImage) -> MPMediaItemArtwork { MPMediaItemArtwork(boundsSize: img.size) { _ in img } }

    private func commands() {
        let c = MPRemoteCommandCenter.shared()
        func on(_ cmd: MPRemoteCommand, _ act: @escaping @MainActor (Player) -> Void) {
            cmd.addTarget { [weak self] _ in
                Task { @MainActor in if let self { act(self) } }
                return .success
            }
        }
        on(c.playCommand) { $0.play() }
        on(c.pauseCommand) { $0.pause() }
        on(c.togglePlayPauseCommand) { $0.toggle() }
        on(c.nextTrackCommand) { $0.next() }
        on(c.previousTrackCommand) { $0.previous() }
        c.changePlaybackPositionCommand.addTarget { [weak self] e in
            guard let e = e as? MPChangePlaybackPositionCommandEvent else { return .commandFailed }
            let t = e.positionTime
            Task { @MainActor in self?.seek(t) }
            return .success
        }
    }
}
