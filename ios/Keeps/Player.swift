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
    var duration: Double { audio?.duration ?? current.flatMap { Library.shared.track($0)?.duration } ?? 0 }
    /// Places in the queue in the order they come: after this song, then from the start again.
    var coming: (next: Range<Int>, again: Range<Int>) { queue.isEmpty ? (0..<0, 0..<0) : (index + 1..<queue.count, 0..<index) }

    @ObservationIgnored private var audio: AVAudioPlayer?
    @ObservationIgnored private var original: [String] = []
    @ObservationIgnored private var timer: Timer?
    @ObservationIgnored private var counted = false
    @ObservationIgnored private var request = 0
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
        guard let audio else { Task { await load(autoplay: true, at: time) }; return }
        do {
            try AVAudioSession.sharedInstance().setCategory(.playback, mode: .default)
            try AVAudioSession.sharedInstance().setActive(true)
        } catch { Library.shared.say("Another app is using the sound"); return }
        playing = audio.play()
        tick(); startTimer(); info()
    }

    func pause() { audio?.pause(); playing = false; timer?.invalidate(); tick(); info(); store() }

    func stop() { audio?.stop(); audio = nil; playing = false; loading = false; time = 0; timer?.invalidate(); info() }

    /// Closes the file of a paused song, so it can be deleted. Playing again fetches it and goes on from the same place.
    func letGo() { audio?.stop(); audio = nil; loading = false; store() }

    func seek(_ t: Double) { time = min(max(0, t), max(0, duration - 0.3)); audio?.currentTime = time; info(); store() }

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
        audio?.stop(); audio = nil; counted = false; time = start; playing = false
        let hold = UIApplication.shared.beginBackgroundTask()
        defer { UIApplication.shared.endBackgroundTask(hold) }
        var skipped = 0
        while let id = current, let t = Library.shared.track(id) {
            if !Library.shared.isHere(id) {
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
                let a = try AVAudioPlayer(contentsOf: Files.audio(t))
                a.delegate = self; a.prepareToPlay()
                if start > 0, skipped == 0 { a.currentTime = min(start, max(0, a.duration - 1)) }
                audio = a
            } catch {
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
            if self.repeating == .one { self.seek(0); self.play() } else { self.next(byHand: false) }
        }
    }

    private func startTimer() {
        timer?.invalidate()
        let t = Timer(timeInterval: 0.5, repeats: true) { [weak self] _ in MainActor.assumeIsolated { self?.tick() } }
        RunLoop.main.add(t, forMode: .common); timer = t
    }

    private func tick() {
        guard let audio else { return }
        time = audio.currentTime
        // Half a song, or half a minute, counts as listening to it.
        if playing, !counted, time > min(30, audio.duration / 2), let c = current { counted = true; Library.shared.played(c) }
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
