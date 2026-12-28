import SwiftUI
import AVKit
import Observation

/// Videos play straight from YouTube, in a size of choice. One can also be saved next to its song, for watching without internet.
/// shortcut: a video downloads while Keeps is open and starts over if that is cut off. Move it into `Downloads` if that becomes a problem.
@MainActor @Observable
final class Videos {
    static let shared = Videos()
    private static let folder: URL = {
        var u = URL.applicationSupportDirectory.appending(path: "Keeps/Video")
        try? FileManager.default.createDirectory(at: u, withIntermediateDirectories: true)
        var v = URLResourceValues(); v.isExcludedFromBackup = true
        try? u.setResourceValues(v)
        return u
    }()

    private(set) var here: Set<String>
    private(set) var arriving: [String: Double] = [:]
    private(set) var problems: [String: String] = [:]
    /// The song whose video YouTube is being asked for.
    private(set) var finding: String?
    /// The picture sizes there are, by song.
    private(set) var heights: [String: [Int]] = [:]
    /// The size wished for, in lines. 0 leaves it to iOS, which goes by the connection.
    var quality = UserDefaults.standard.integer(forKey: "videoQuality") { didSet { UserDefaults.standard.set(quality, forKey: "videoQuality") } }
    /// A song whose video comes from YouTube although it is saved, because another size was chosen.
    var online: String?
    @ObservationIgnored private var ids: [String: String] = [:]
    /// AVFoundation does not hold on to it.
    @ObservationIgnored private var sizer: OneSize?
    /// The video fills the screen.
    var full = false
    @ObservationIgnored private var tasks: [String: Task<Void, Never>] = [:]

    private init() {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: Self.folder.path)) ?? []
        here = Set(names.map { ($0 as NSString).deletingPathExtension })
    }

    static func file(_ id: String) -> URL { folder.appending(path: "\(id).mp4") }
    var bytes: Int { here.reduce(0) { $0 + Files.size(Self.file($1)) } }

    func delete(_ id: String) {
        let wasHere = here.contains(id)
        tasks[id]?.cancel(); here.remove(id); problems[id] = nil
        if Player.shared.current == id, Player.shared.film != nil, wasHere, online != id { Player.shared.watch(false) }
        try? FileManager.default.removeItem(at: Self.file(id))
    }

    /// The stream of a song's video, or nil with the reason in `problems`.
    func find(_ t: Track) async -> YouTubeClient.Live? {
        finding = t.id; problems[t.id] = nil
        defer { if finding == t.id { finding = nil } }
        do {
            let v: String
            if let known = ids[t.id] { v = known } else { v = try await YouTubeClient.shared.video(of: t); ids[t.id] = v }
            let l = try await YouTubeClient.shared.live(v)
            guard !l.manifest.heights.isEmpty else { throw Trouble(text: "YouTube has no video of this song.", final: true) }
            heights[t.id] = l.manifest.heights
            return l
        } catch { if !(error is CancellationError) { problems[t.id] = error.localizedDescription }; return nil }
    }
    func failed(_ id: String) { problems[id] = "The video did not start." }

    /// What a player opens: the list as YouTube gives it, or one with only the chosen size in it.
    func asset(_ l: YouTubeClient.Live) -> AVURLAsset {
        guard let text = l.manifest.only(quality == 0 ? nil : quality) else { return AVURLAsset(url: l.url) }
        let one = OneSize(text), a = AVURLAsset(url: OneSize.url)
        a.resourceLoader.setDelegate(one, queue: .main); sizer = one
        return a
    }

    func save(_ t: Track) {
        guard !here.contains(t.id), tasks[t.id] == nil else { return }
        Library.shared.keep(t.id)   // a saved video belongs to a saved song, or it could not be found again
        arriving[t.id] = 0; problems[t.id] = nil
        tasks[t.id] = Task {
            let hold = UIApplication.shared.beginBackgroundTask()
            defer { UIApplication.shared.endBackgroundTask(hold); tasks[t.id] = nil; arriving[t.id] = nil }
            do {
                try await fetch(t)
                here.insert(t.id); if Player.shared.film != nil, Player.shared.current == t.id { online = t.id }   // what plays now plays on
                Library.shared.say("Saved the video of \(t.title)")
            } catch {
                if !Task.isCancelled { Library.shared.say(error is URLError ? "The internet connection was lost." : (error as? Trouble)?.text ?? "The video could not be saved.") }
            }
        }
    }

    /// YouTube keeps picture and sound apart, so both are fetched and put into one file.
    private func fetch(_ t: Track) async throws {
        let yt = YouTubeClient.shared, v = try await yt.video(of: t)
        let picture = try await yt.stream(v, video: quality == 0 ? 720 : quality), sound = try await yt.stream(v)
        let work = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: work, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: work) }
        let step = 4 << 20, parts = [(picture, work.appending(path: "v.mp4")), (sound, work.appending(path: "a.m4a"))]
        var done = 0
        for (s, file) in parts {
            FileManager.default.createFile(atPath: file.path, contents: nil)
            let h = try FileHandle(forWritingTo: file)
            defer { try? h.close() }
            for from in stride(from: 0, to: s.size, by: step) {
                let to = min(s.size, from + step)
                let (d, a) = try await URLSession.shared.data(for: YouTubeClient.request(s, from: from, to: to))
                guard (a as? HTTPURLResponse)?.statusCode == 200, d.count == to - from else { throw Trouble(text: "YouTube stopped the download.") }
                try h.write(contentsOf: d)
                done += d.count; arriving[t.id] = Double(done) / Double(picture.size + sound.size)
            }
        }
        try Task.checkCancellation()
        try? FileManager.default.removeItem(at: Self.file(t.id))
        try await Self.join(parts[0].1, parts[1].1, Self.file(t.id))
        if Task.isCancelled { try? FileManager.default.removeItem(at: Self.file(t.id)); throw CancellationError() }
    }

    private nonisolated static func join(_ picture: URL, _ sound: URL, _ to: URL) async throws {
        let mix = AVMutableComposition(), broken = Trouble(text: "The video was damaged on the way.")
        for (url, kind) in [(picture, AVMediaType.video), (sound, AVMediaType.audio)] {
            let asset = AVURLAsset(url: url), length = try await asset.load(.duration)
            guard length > .zero, let from = try await asset.loadTracks(withMediaType: kind).first,
                  let track = mix.addMutableTrack(withMediaType: kind, preferredTrackID: kCMPersistentTrackID_Invalid) else { throw broken }
            try track.insertTimeRange(CMTimeRange(start: .zero, duration: length), of: from, at: .zero)
        }
        guard let out = AVAssetExportSession(asset: mix, presetName: AVAssetExportPresetPassthrough) else { throw broken }
        try await out.export(to: to, as: .mp4)
    }
}

/// Hands AVPlayer a streaming list written here. What the list points to comes from YouTube as always.
private final class OneSize: NSObject, AVAssetResourceLoaderDelegate {
    static let url = URL(string: "keeps-list://video.m3u8")!
    private let list: Data
    init(_ text: String) { list = Data(text.utf8) }
    func resourceLoader(_ l: AVAssetResourceLoader, shouldWaitForLoadingOfRequestedResource r: AVAssetResourceLoadingRequest) -> Bool {
        guard r.request.url?.scheme == Self.url.scheme else { return false }
        r.contentInformationRequest?.contentType = "public.m3u-playlist"
        r.contentInformationRequest?.contentLength = Int64(list.count)
        r.dataRequest?.respond(with: list); r.finishLoading()
        return true
    }
}

/// The picture size and saving, on the video itself.
struct QualityMenu: View {
    let track: Track
    private let videos = Videos.shared
    var body: some View {
        let sizes = videos.heights[track.id] ?? [], here = videos.here.contains(track.id), saved = here && videos.online != track.id
        let shown = saved ? "Saved" : videos.quality == 0 ? "Auto" : "\(Manifest.nearest(videos.quality, sizes) ?? videos.quality)p"
        Menu {
            SwiftUI.Picker("Quality", selection: Binding(get: { saved ? -1 : videos.quality == 0 ? 0 : Manifest.nearest(videos.quality, sizes) ?? 0 }, set: { Player.shared.size($0) })) {
                Text("Auto").tag(0); ForEach(sizes, id: \.self) { Text(verbatim: "\($0)p").tag($0) }
            }
            if videos.arriving[track.id] != nil { Button("Stop saving") { videos.delete(track.id) } }
            else if here { Button("Delete the saved video", role: .destructive) { videos.delete(track.id) } }
            else { Button("Save video on this iPhone", image: ImageResource(name: "i.download", bundle: .main)) { videos.save(track) } }
        } label: {
            HStack(spacing: 6) { Text(videos.arriving[track.id].map { "Saving \(Int($0 * 100))%" } ?? shown).font(.keeps(14, .bold)); Glyph("down", 9) }
                .foregroundStyle(.white).padding(.horizontal, 12).frame(height: 34).background(.black.opacity(0.55), in: Capsule()).padding(8).contentShape(Rectangle())
        }.accessibilityLabel("Video quality").accessibilityValue(shown).task(id: track.id) { if videos.heights[track.id] == nil { _ = await videos.find(track) } }
    }
}

/// The moving picture of what plays, without buttons of its own.
struct FilmView: UIViewRepresentable {
    let film: AVPlayer
    final class Screen: UIView { override class var layerClass: AnyClass { AVPlayerLayer.self } }
    func makeUIView(context: Context) -> Screen { Screen() }
    func updateUIView(_ v: Screen, context: Context) { (v.layer as? AVPlayerLayer)?.player = film }
}

/// The video over the whole screen, sideways. Same song, same buttons, same place in the queue as the player below it.
struct VideoView: View {
    @Environment(Library.self) private var library
    @Environment(Player.self) private var player
    private let videos = Videos.shared
    @State private var buttons = true
    @State private var touched = 0

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            if let f = player.film { FilmView(film: f).ignoresSafeArea() } else { Cover(id: player.current, radius: 14).frame(width: 200) }
            Color.clear.contentShape(Rectangle()).onTapGesture { buttons.toggle(); touched += 1 }
                .accessibilityLabel("Video").accessibilityAddTraits(.isButton).accessibilityIdentifier("full video")
            if buttons { controls.transition(.opacity) }
        }
        .foregroundStyle(.white).environment(\.colorScheme, .dark).statusBarHidden()
        .animation(.easeOut(duration: 0.2), value: buttons)
        .task(id: "\(touched) \(player.playing)") {
            // Out of the way after a moment, unless paused or read aloud.
            guard player.playing, !UIAccessibility.isVoiceOverRunning, (try? await Task.sleep(for: .seconds(4))) != nil else { return }
            buttons = false
        }
        .onAppear { turn(.landscape) }
        .onDisappear { turn(.portrait) }
    }

    private var controls: some View {
        VStack(spacing: 0) {
            HStack(spacing: 4) {
                Button { videos.full = false } label: { Icon(name: "down") }.accessibilityLabel("Close full screen")
                VStack(alignment: .leading, spacing: 2) {
                    let t = player.current.flatMap { library.track($0) }
                    Text(t?.title ?? "").font(.keeps(17, .bold)); Text(t?.artist ?? "").font(.keeps(14)).opacity(0.8)
                }.lineLimit(1)
                Spacer()
                if let t = player.current.flatMap({ library.track($0) }) { QualityMenu(track: t) }
                AirPlay().frame(width: 44, height: 44).overlay { Glyph("airplay", 20).allowsHitTesting(false) }
            }
            Spacer()
            HStack(spacing: 44) {
                Button { touched += 1; player.previous() } label: { Icon(name: "previous", size: 25, fill: true) }.accessibilityLabel("Previous")
                Button { player.toggle() } label: { Icon(name: player.playing ? "pause" : "play", size: 38, fill: true) }.accessibilityLabel(player.playing ? "Pause" : "Play")
                Button { touched += 1; player.next() } label: { Icon(name: "next", size: 25, fill: true) }.accessibilityLabel("Next")
            }
            Spacer()
            Scrubber(tint: .white) { touched += 1 }
        }
        .padding(.horizontal, 24).padding(.vertical, 12)
        .background { Color.black.opacity(0.45).ignoresSafeArea().allowsHitTesting(false) }
    }

    private func turn(_ to: UIInterfaceOrientationMask) {
        AppDelegate.turns = to
        guard let s = UIApplication.shared.connectedScenes.first as? UIWindowScene else { return }
        for w in s.windows { w.rootViewController?.setNeedsUpdateOfSupportedInterfaceOrientations(); w.rootViewController?.presentedViewController?.setNeedsUpdateOfSupportedInterfaceOrientations() }
        s.requestGeometryUpdate(.iOS(interfaceOrientations: to))
    }
}
