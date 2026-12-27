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
    /// The song whose video is on the screen.
    var open: String?
    @ObservationIgnored private var tasks: [String: Task<Void, Never>] = [:]

    private init() {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: Self.folder.path)) ?? []
        here = Set(names.map { ($0 as NSString).deletingPathExtension })
    }

    static func file(_ id: String) -> URL { folder.appending(path: "\(id).mp4") }
    var bytes: Int { here.reduce(0) { $0 + Files.size(Self.file($1)) } }

    func delete(_ id: String) {
        tasks[id]?.cancel(); here.remove(id); problems[id] = nil
        if open == id { open = nil }
        try? FileManager.default.removeItem(at: Self.file(id))
    }

    func save(_ t: Track) {
        guard !here.contains(t.id), tasks[t.id] == nil else { return }
        arriving[t.id] = 0; problems[t.id] = nil
        tasks[t.id] = Task {
            let hold = UIApplication.shared.beginBackgroundTask()
            defer { UIApplication.shared.endBackgroundTask(hold); tasks[t.id] = nil; arriving[t.id] = nil }
            do {
                try await fetch(t)
                here.insert(t.id)
                if open != t.id { Library.shared.say("Saved the video of \(t.title)") }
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

/// Saves the video if it is not here yet, then plays it. Turns with the iPhone.
struct VideoView: View {
    @Environment(Library.self) private var library
    let id: String
    private let videos = Videos.shared
    @State private var player: AVPlayer?

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 4) {
                Button { videos.open = nil } label: { Icon(name: "x") }.accessibilityLabel("Close video")
                Text(library.track(id)?.title ?? "").font(.keeps(16, .medium)).lineLimit(1).frame(maxWidth: .infinity)
                Button { videos.delete(id) } label: { Icon(name: "bin") }.accessibilityLabel(player == nil ? "Stop saving the video" : "Delete video")
            }.padding(.horizontal, 8)
            if let player { VideoPlayer(player: player).accessibilityIdentifier("video") } else { waiting }
        }
        .foregroundStyle(.white).background(Color.black.ignoresSafeArea()).environment(\.colorScheme, .dark)
        .onAppear { Player.shared.pause(); turn(.allButUpsideDown); if let t = library.track(id) { videos.save(t) } }
        .onDisappear { player?.pause(); turn(.portrait) }
        .task(id: videos.here.contains(id)) {
            guard videos.here.contains(id), player == nil else { return }
            try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .moviePlayback)
            try? AVAudioSession.sharedInstance().setActive(true)
            player = AVPlayer(url: Videos.file(id)); player?.play()
        }
    }

    private var waiting: some View {
        VStack(spacing: 18) {
            Cover(id: id, radius: 14).frame(width: 180)
            if let p = videos.problems[id] {
                Text(p).multilineTextAlignment(.center)
                Button("Try again") { if let t = library.track(id) { videos.save(t) } }.buttonStyle(Pill(strong: true))
            } else {
                Text("Saving the video, \(Int((videos.arriving[id] ?? 0) * 100))%")
                ProgressView(value: videos.arriving[id] ?? 0).tint(.white).frame(width: 220)
                Text("Keep the app open. You can close this page and listen to music meanwhile.").font(.keeps(14)).opacity(0.7).multilineTextAlignment(.center)
            }
        }.font(.keeps(16)).padding(30).frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func turn(_ to: UIInterfaceOrientationMask) {
        AppDelegate.turns = to
        guard let s = UIApplication.shared.connectedScenes.first as? UIWindowScene else { return }
        for w in s.windows { w.rootViewController?.setNeedsUpdateOfSupportedInterfaceOrientations(); w.rootViewController?.presentedViewController?.setNeedsUpdateOfSupportedInterfaceOrientations() }
        if to == .portrait { s.requestGeometryUpdate(.iOS(interfaceOrientations: .portrait)) }
    }
}
