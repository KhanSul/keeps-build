import SwiftUI
import AVKit
import Observation

/// Videos saved next to their songs, for watching without internet. Only made when asked for.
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
        tasks[id]?.cancel(); here.remove(id); problems[id] = nil
        if Player.shared.current == id, Player.shared.film != nil { Player.shared.watch(false) }
        try? FileManager.default.removeItem(at: Self.file(id))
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
                here.insert(t.id)
                let p = Player.shared
                if p.watching, p.current == t.id { p.watch(true) } else { Library.shared.say("Saved the video of \(t.title)") }
            } catch {
                if !Task.isCancelled { problems[t.id] = error is URLError ? "The internet connection was lost." : (error as? Trouble)?.text ?? "The video could not be saved." }
            }
        }
    }

    /// YouTube keeps picture and sound apart, so both are fetched and put into one file.
    private func fetch(_ t: Track) async throws {
        let yt = YouTubeClient.shared, v = try await yt.video(of: t)
        let picture = try await yt.stream(v, video: true), sound = try await yt.stream(v)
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
