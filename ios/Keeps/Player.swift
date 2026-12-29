import AVFoundation
import MediaPlayer
import Observation
import UIKit

@MainActor @Observable
final class Player: NSObject {
    static let shared = Player()
    enum Repeat: Int { case off, all, one }

    private(set) var queue: [String] = []
    private(set) var index = 0
    private(set) var playing = false
    private(set) var loading = false
    private(set) var time: Double = 0
    /// Playing, but the stream has to catch up first.
    private(set) var waiting = false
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
    /// Places in the queue in the order they really come. The list goes round only when it is set to repeat.
    var coming: [Int] { queue.isEmpty ? [] : Array(index + 1..<queue.count) + (repeating == .all ? Array(0..<index) : []) }
    /// Chosen by the person, not one of the similar songs.
    func isOwn(_ place: Int) -> Bool { grown.map { place < $0 } ?? true }
    /// The place from which on Keeps itself added songs that go well with the last one.
    private(set) var grown: Int?
    /// Whether it does that.
    var goesOn = UserDefaults.standard.object(forKey: "goesOn") as? Bool ?? true { didSet { UserDefaults.standard.set(goesOn, forKey: "goesOn"); if goesOn { Task { await grow() } } else { shrink() } } }
    /// When to go quiet: at a time, or when this song ends.
    private(set) var sleepAt: Date?
    private(set) var sleepAfterSong = false
    func sleep(minutes: Int?) { sleepAt = minutes.map { Date().addingTimeInterval(Double($0) * 60) }; sleepAfterSong = false }
    func sleepAfterThisSong() { sleepAt = nil; sleepAfterSong = true }

    @ObservationIgnored private var audio: (any Sounding)?
    /// The song the equalizer could not open, so it is not tried again at every touch of a slider.
    @ObservationIgnored private var unfit: String?
    @ObservationIgnored private var filmLength = 0.0
    @ObservationIgnored private var original: [String] = []
    @ObservationIgnored private var timer: Timer?
    @ObservationIgnored private var counted = false
    @ObservationIgnored private var request = 0
    /// Counts the lists begun by hand, so a late answer does not replace a newer choice.
    @ObservationIgnored private var choice = 0
    /// The song being heard, for how long, and how much of that is written down.
    @ObservationIgnored private var hearing: Track?
    @ObservationIgnored private var heard = 0.0
    @ObservationIgnored private var noted = 0.0
    @ObservationIgnored private var resumeAfterCall = false
    /// Songs put into Up next by hand that were not heard yet, in their order: right after this one, and at the end. They stay when another list is played.
    /// shortcut: forgotten when the app is closed for good, the order in Up next stays then. Store them if that is missed.
    @ObservationIgnored private var picked: [String] = []
    @ObservationIgnored private var late: [String] = []
    private func unpick(_ id: String?) { picked.removeAll { $0 == id }; late.removeAll { $0 == id } }
    /// Drops what was already passed.
    private func trim() { let coming = Set(queue.dropFirst(index + 1)); picked.removeAll { !coming.contains($0) }; late.removeAll { !coming.contains($0) } }
    /// How many of them come right after this song.
    private var ahead: Int { queue.dropFirst(index + 1).prefix { picked.contains($0) }.count }
    /// Where the video is going, until it is there.
    @ObservationIgnored private var aim: Double?
    /// Where a stream last broke off, so it is not begun again and again at the same place.
    @ObservationIgnored private var broken = (id: "", at: 0.0)

    private override init() {
        super.init()
        let d = UserDefaults.standard
        queue = d.stringArray(forKey: "queue") ?? []
        original = d.stringArray(forKey: "original") ?? queue
        shuffled = d.bool(forKey: "shuffled"); repeating = Repeat(rawValue: d.integer(forKey: "repeating")) ?? .off
        index = d.integer(forKey: "queueIndex")
        time = d.double(forKey: "queueTime"); grown = d.object(forKey: "grown") as? Int
        if !queue.indices.contains(index) { queue = []; index = 0; time = 0; grown = nil }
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
        n.addObserver(forName: AVPlayerItem.failedToPlayToEndTimeNotification, object: nil, queue: .main) { [weak self] note in
            let item = note.object as? AVPlayerItem
            MainActor.assumeIsolated { if let self, let item, item === self.film?.currentItem { self.broke() } }
        }
        n.addObserver(forName: AVAudioSession.routeChangeNotification, object: nil, queue: .main) { [weak self] note in
            let why = note.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt
            // Headphones came out: go quiet, as every music app does.
            if why == AVAudioSession.RouteChangeReason.oldDeviceUnavailable.rawValue { MainActor.assumeIsolated { self?.pause() } }
        }
        // The system's sound service started over, and what was made before it is silent.
        n.addObserver(forName: AVAudioSession.mediaServicesWereResetNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, self.audio != nil else { return }
                let go = self.playing, at = self.time
                self.pause()
                Task { await self.load(autoplay: go, at: at) }
            }
        }
    }

    // MARK: Choosing what plays

    func play(_ ids: [String], from id: String? = nil, shuffle: Bool? = nil) {
        guard !ids.isEmpty else { return }
        if let shuffle { shuffled = shuffle }
        let first = id ?? (shuffled ? ids.randomElement()! : ids[0])
        trim(); unpick(first)
        let list = ids.filter { !picked.contains($0) && !late.contains($0) }   // or they would come twice
        original = list; grown = nil; choice += 1
        if shuffled { queue = [first] + list.filter { $0 != first }.shuffled(); index = 0 }
        else { queue = list; index = list.firstIndex(of: first) ?? 0 }
        queue.insert(contentsOf: picked, at: min(queue.count, index + 1)); original.insert(contentsOf: picked, at: min(original.count, (original.firstIndex(of: first) ?? 0) + 1))
        queue += late; original += late
        Task { await load(autoplay: true) }
    }

    /// Goes from cover to video or back, at the same moment of the song. The song plays on while YouTube is asked for the video.
    func watch(_ on: Bool) {
        watching = on
        guard let id = current, let t = Library.shared.track(id), on != (film != nil) else { return }
        Task {
            if on, !Videos.shared.here.contains(id), await Videos.shared.find(t) == nil { return }
            if watching == on, current == id, on != (film != nil) { await load(autoplay: playing || loading, at: time) }
        }
    }

    /// Another picture size, from the same moment on. A saved video has one size, so any other comes from YouTube.
    func size(_ height: Int) {
        Videos.shared.quality = height; Videos.shared.online = current
        if film != nil { Task { await load(autoplay: playing || loading, at: time) } }
    }

    /// Plays a song's video in the big player.
    func watch(_ t: Track, among ids: [String]) {
        watching = true; open = true
        play(ids.contains(t.id) ? ids : [t.id], from: t.id)   // a visitor is not among the songs of the library
    }

    /// Out of what is coming, so a song put elsewhere by hand moves there instead of coming twice.
    private func pull(_ id: String) {
        trim(); unpick(id)
        while let i = queue.indices.last(where: { $0 > index && queue[$0] == id }) {
            queue.remove(at: i)
            if let g = grown, i < g { grown = g - 1 }
            if let k = original.lastIndex(of: id) { original.remove(at: k) }
        }
    }

    func playNext(_ id: String) {
        if queue.isEmpty { play([id]); return }
        pull(id)
        let n = ahead, place = min(queue.count, index + 1 + n)
        queue.insert(id, at: place)
        original.insert(id, at: min(original.count, (current.flatMap { original.firstIndex(of: $0) } ?? original.count - 1) + 1 + n)); picked.insert(id, at: min(n, picked.count))
        if let g = grown { grown = max(g, place) + 1 }   // chosen by hand, so not one of the similar songs
        Library.shared.say("Plays next"); store()
    }

    func playLast(_ id: String) {
        if queue.isEmpty { play([id]); return }
        pull(id); shrink(); queue.append(id); original.append(id); late.append(id)
        Library.shared.say("Added to the end of Up next"); store()
    }

    /// Takes one place out of what is coming, not the song out of the library.
    func skip(_ place: Int) {
        guard queue.indices.contains(place), place != index else { return }
        let id = queue.remove(at: place)
        if place < index { index -= 1 }
        if let g = grown, place < g { grown = g - 1 }
        if let i = original.lastIndex(of: id) { original.remove(at: i) }
        unpick(id); store(); Task { await grow() }
    }

    /// Songs that go well with this one, without saving them.
    func radio(_ t: Track) async {
        guard let v = t.videoId else { return }
        Library.shared.say("Finding songs like \(t.title)")
        let mine = choice
        do {
            let found = try await YouTubeClient.shared.radio(v)
            guard mine == choice else { return }
            let ids = Library.shared.visit([t.item] + found)
            guard ids.count > 1 else { throw Trouble(text: "YouTube Music has no songs like this one.") }
            play(ids, from: t.id, shuffle: false)
        } catch { Library.shared.say(error.localizedDescription) }
    }

    /// On the last song of a list, looks for similar ones to follow it. Early, so they are ready with the screen locked.
    private func grow() async {
        guard goesOn, repeating == .off, let id = current, index == queue.count - 1, let v = Library.shared.track(id)?.videoId else { return }
        let hold = UIApplication.shared.beginBackgroundTask(); defer { UIApplication.shared.endBackgroundTask(hold) }
        guard let found = try? await YouTubeClient.shared.radio(v), goesOn, repeating == .off, current == id, index == queue.count - 1 else { return }
        let new = Library.shared.visit(Array(found.filter { $0.videoId.map { !queue.contains("yt_" + $0) } ?? false }.prefix(25)))
        guard let first = new.first else { return }
        grown = grown ?? queue.count; queue += new; original += new; store()
        await prepare(first)
    }

    /// Has the next song ready before this one ends, so playback carries on with the screen locked. For a visitor, only its link.
    private func prepare(_ id: String) async {
        if Library.shared.isGuest(id), let v = Library.shared.track(id)?.videoId { _ = try? await YouTubeClient.shared.live(v) } else { _ = await Library.shared.ensureHere(id) }
    }
    private func shrink() {
        guard let g = grown else { return }
        let from = min(max(g, index + 1), queue.count), gone = Set(queue[from...]); queue.removeSubrange(from...); original.removeAll { gone.contains($0) && !queue.contains($0) }; grown = nil; store()
    }

    func jump(to position: Int) { guard queue.indices.contains(position) else { return }; index = position; Task { await load(autoplay: true) } }

    func toggleShuffle() {
        shuffled.toggle(); shrink()
        guard let c = current else { return }
        trim(); unpick(c)
        if shuffled { queue = [c] + picked + original.filter { $0 != c && !picked.contains($0) && !late.contains($0) }.shuffled() + late; index = 0 }
        else { queue = original; index = original.firstIndex(of: c) ?? 0 }
        store(); Task { await grow() }
    }

    func forget(_ id: String) {
        let heardNow = current == id, go = heardNow && (playing || loading)
        if heardNow { stop() }
        // The one after it takes its place and plays on.
        let place = queue.prefix(index).filter { $0 != id }.count
        if let g = grown { grown = queue.prefix(g).filter { $0 != id }.count }
        queue.removeAll { $0 == id }; original.removeAll { $0 == id }; unpick(id)
        index = place < queue.count ? place : 0
        store(); info()
        if go, place < queue.count { Task { await load(autoplay: true) } }
    }

    // MARK: Transport

    func toggle() { playing || loading ? pause() : play() }
    func turnRepeat() { repeating = Repeat(rawValue: (repeating.rawValue + 1) % 3)!; if repeating == .off { Task { await grow() } } else { shrink() }; store() }

    func play() {
        if let s = sleepAt, s <= .now { sleepAt = nil }   // ran out while nothing played
        Toys.shared.quiet()
        if dead { broken = ("", 0); playing = true; broke(); return }   // broke off while paused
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

    func pause() {
        if loading { request += 1; loading = false }   // or it would start to play by itself a moment later
        note(); audio?.pause(); film?.pause(); playing = false; waiting = false; timer?.invalidate(); tick(); info(); store()
    }

    private func close() { audio?.onEnd = nil; audio?.stop(); audio = nil; film?.pause(); film = nil; aim = nil }

    func stop() { request += 1; fresh(nil); close(); playing = false; loading = false; waiting = false; time = 0; timer?.invalidate(); info() }

    /// Closes the file of a paused song, so it can be deleted. Playing again fetches it and goes on from the same place.
    func letGo() { close(); loading = false; store() }

    func seek(_ t: Double) {
        time = min(max(0, t), max(0, duration - 0.3)); audio?.currentTime = time
        go(to: time); info(); store()
    }

    /// The video moves there while it plays on. Never waited for: over a stream it can take long, or not end at all.
    private func go(to t: Double) {
        guard let film else { return }
        aim = t
        film.seek(to: CMTime(seconds: t, preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: .zero) { @Sendable [weak self] done in
            Task { @MainActor in if done { self?.aim = nil } }
        }
    }

    func next(byHand: Bool = true) {
        guard !queue.isEmpty else { return }
        if index + 1 < queue.count { index += 1 }
        else if repeating == .all || byHand { index = 0; if queue.count == 1 && !byHand { seek(0) } }
        else {
            pause(); seek(0)
            // Similar songs could not be found before, for lack of a connection for example. One more try.
            let mine = request
            Task { await grow(); if mine == request, !playing, index + 1 < queue.count { index += 1; await load(autoplay: true) } }
            return
        }
        Task { await load(autoplay: true) }
    }

    func previous() {
        if time > 4 || index == 0 { seek(0) } else { index -= 1; Task { await load(autoplay: true) } }
    }

    // MARK: Loading

    /// A stream broke off: its link ran out, or the network changed. Once more with a new link, from the same place.
    private func broke() {
        guard let id = current else { return }
        let go = playing, at = time, again = id != broken.id || at > broken.at + 5
        broken = (id, at); close()   // first of all, or the dead stream is noticed again and again
        if !again { pause(); Library.shared.say("The connection to YouTube was lost") }
        Task { await YouTubeClient.shared.forgetLive(); if again, current == id { await load(autoplay: go, at: at) } }
    }

    private var dead: Bool { (audio as? StreamSound)?.broken == true || film?.currentItem?.status == .failed }

    private func streaming(_ t: Track) async -> StreamSound? {
        // A kept link may be too old, so one new link is worth a try.
        for _ in 0..<2 {
            guard let v = t.videoId, let l = try? await YouTubeClient.shared.live(v), let u = l.manifest.sound.flatMap(URL.init) else { return nil }
            guard let s = await StreamSound(u, l.seconds) else { await YouTubeClient.shared.forgetLive(); continue }
            s.onEnd = { [weak self] in self?.ended() }; s.onBreak = { [weak self] in self?.broke() }
            return s
        }
        return nil
    }

    /// Plays the current song. One that is not on the phone is heard straight from YouTube. Skips past songs it cannot reach.
    private func load(autoplay: Bool, at start: Double = 0) async {
        request += 1; let mine = request, awake = sleepAt.map { $0 > .now } ?? false
        note()
        close(); time = start; playing = false; loading = false; waiting = false
        let hold = UIApplication.shared.beginBackgroundTask()
        defer { UIApplication.shared.endBackgroundTask(hold) }
        var skipped = 0, blind: String?   // the song whose video did not start
        while let id = current, let t = Library.shared.track(id) {
            var live: YouTubeClient.Live?, stream: StreamSound?
            var saved = Videos.shared.here.contains(id) && (Videos.shared.online != id || Library.shared.offline)
            if watching, !saved, blind != id {
                loading = true; info()
                live = await Videos.shared.find(t)
                guard mine == request else { return }
                loading = false
                if live == nil, Videos.shared.here.contains(id) { Videos.shared.online = nil; saved = true }
            }
            let video = watching && blind != id && (saved || live != nil)
            if !video, !Library.shared.isHere(id) {
                loading = true; info()
                stream = await streaming(t)
                guard mine == request else { stream?.stop(); return }
                var ok = stream != nil
                if !ok { ok = await Library.shared.ensureHere(id) }
                // A song of the library also comes to the phone, behind what is heard.
                else if !Library.shared.isGuest(id) { Task { _ = await Library.shared.ensureHere(id) } }
                guard mine == request else { return }
                loading = false
                if !ok {
                    skipped += 1
                    let none = !queue.contains { Library.shared.isHere($0) }
                    if skipped >= queue.count || none && (Library.shared.offline || skipped > 3) {
                        Library.shared.say(Library.shared.offline ? "This song is not downloaded, and there is no internet" : Library.shared.lastProblem); info(); return
                    }
                    index = (index + 1) % queue.count; time = 0; continue
                }
            }
            do {
                if video {
                    let asset = live.map { Videos.shared.asset($0) } ?? AVURLAsset(url: Videos.file(id)), length: Double
                    let f = AVPlayer(playerItem: AVPlayerItem(asset: asset))
                    f.audiovisualBackgroundPlaybackPolicy = .continuesIfPossible   // the sound goes on with the screen locked
                    if let live {
                        loading = true; info()
                        let ok = await StreamSound.ready(f.currentItem!)
                        guard mine == request else { return }
                        loading = false; length = live.seconds
                        if !ok { blind = id; await YouTubeClient.shared.forgetLive(); Videos.shared.failed(id); continue }
                        if !watching { continue }   // back to the song meanwhile
                    } else { length = try await asset.load(.duration).seconds }
                    guard mine == request else { return }
                    filmLength = length; film = f
                    // Video and song differ in length. Past the end of the other one, it starts over.
                    if start > 0, start < length - 1, skipped == 0 { go(to: start) }
                } else {
                    let a: any Sounding = if let stream { stream } else { try sounding(t) }
                    if start > 0, start < a.duration - 1, skipped == 0 { a.currentTime = start }
                    audio = a
                }
                if hearing?.id != t.id || start == 0 { fresh(t) }
                unpick(id)
            } catch {
                guard mine == request else { return }
                Library.shared.say("\(t.title) could not be played")
                skipped += 1
                if skipped >= queue.count { return }
                index = (index + 1) % queue.count; time = 0; continue
            }
            if skipped > 0 { Library.shared.say(skipped == 1 ? "Skipped a song that could not be downloaded" : "Skipped \(skipped) songs that could not be downloaded") }
            // The sleep timer may run out while a song is fetched.
            if autoplay, awake, let s = sleepAt, s <= .now { sleepAt = nil; info(); Library.shared.say("Good night") }
            else if autoplay { play() } else { info() }
            store()
            Library.shared.emptyVisitors(but: Set(queue[max(0, index - 1)..<min(queue.count, index + 3)]))
            if queue.indices.contains(index + 1) { let next = queue[index + 1]; Task { await prepare(next) } } else { Task { await grow() } }
            return
        }
        info()
    }

    /// The plain player while the sound is flat. The equalizer otherwise, unless it cannot read the file rightly.
    private func sounding(_ t: Track) throws -> any Sounding {
        Sound.shared.learn(t)
        let plain = try FileSound(Files.audio(t))
        var made: any Sounding = plain
        if Sound.shared.on {
            let eq = try? EngineSound(Files.audio(t), Sound.shared.bands)
            if let eq, abs(eq.duration - plain.duration) <= 2 { made = eq } else { eq?.stop(); unfit = t.id }
        }
        made.onEnd = { [weak self] in self?.ended() }
        return made
    }

    /// A sound setting changed. New gains are heard at once. Only turning the equalizer on or off changes what plays the file, at the same place.
    func tune() {
        guard let id = current, let t = Library.shared.track(id) else { return }
        Sound.shared.learn(t)
        guard let old = audio else { return }
        let on = Sound.shared.on
        if on, let eq = old as? EngineSound { eq.set(Sound.shared.bands); return }
        guard old is EngineSound || (on && unfit != id), let new = try? sounding(t) else { return }
        let at = old.currentTime
        old.onEnd = nil; old.stop()
        new.currentTime = at; audio = new
        if playing, !new.play() { pause() }
    }

    private func ended() {
        if sleepAfterSong {
            sleepAfterSong = false; pause()
            if index + 1 < queue.count { index += 1; Task { await load(autoplay: false) } } else { seek(0) }
            return
        }
        if repeating == .one { fresh(hearing); seek(0); play() } else { next(byHand: false) }
    }

    private func startTimer() {
        timer?.invalidate()
        let t = Timer(timeInterval: 0.5, repeats: true) { [weak self] _ in MainActor.assumeIsolated { if let self { if self.playing { if !self.waiting { self.heard += 0.5 }; if let c = self.current, self.heard == (Library.shared.isGuest(c) ? 30 : 5), !self.waiting { Library.shared.heard(c) } }; self.tick() } } }
        RunLoop.main.add(t, forMode: .common); timer = t
    }

    private func tick() {
        if let f = film, let a = aim, f.currentTime().seconds > a, f.currentTime().seconds < a + 5 { aim = nil }
        guard let now = (film == nil ? nil : aim) ?? film?.currentTime().seconds ?? audio?.currentTime, now.isFinite else { return }
        time = now
        let slow = playing && (film.map { $0.timeControlStatus == .waitingToPlayAtSpecifiedRate } ?? (audio as? StreamSound)?.waiting ?? false)
        if slow != waiting { waiting = slow }
        if dead { broke(); return }
        if let s = sleepAt, s <= .now { sleepAt = nil; if playing { pause(); Library.shared.say("Good night"); return } }
        // Half a song, or half a minute, counts as listening to it.
        if playing, !counted, heard > min(30, duration / 2), let c = current { counted = true; Library.shared.played(c) }
        if playing, Int(time) % 10 == 0 { store() }
    }

    private func store() {
        let d = UserDefaults.standard
        d.set(queue, forKey: "queue"); d.set(original, forKey: "original"); d.set(shuffled, forKey: "shuffled"); d.set(repeating.rawValue, forKey: "repeating"); d.set(index, forKey: "queueIndex"); d.set(grown as Any?, forKey: "grown"); d.set(time, forKey: "queueTime")
    }

    // MARK: Lock screen and headphones

    private func info() {
        Shown.update()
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
