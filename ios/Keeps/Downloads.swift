import AVFoundation
import Foundation

/// Where files live on the phone.
enum Files {
    static let base: URL = {
        let u = URL.applicationSupportDirectory.appending(path: "Keeps")
        for d in ["Audio", "Covers", "Parts"] {
            // Songs must stay readable while the phone is locked.
            var f = u.appending(path: d)
            try? FileManager.default.createDirectory(at: f, withIntermediateDirectories: true,
                attributes: [.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication])
            // Audio can always be fetched again, so it should not fill the iCloud backup. The library itself is backed up.
            var v = URLResourceValues(); v.isExcludedFromBackup = d != "Covers"
            try? f.setResourceValues(v)
        }
        return u
    }()
    static func audio(_ t: Track) -> URL { audio(t.id) }
    static func audio(_ id: String) -> URL { base.appending(path: "Audio/\(id).m4a") }
    static func cover(_ id: String) -> URL { base.appending(path: "Covers/\(id).jpg") }
    /// A cover picture of the person's own.
    static func photo(_ name: String) -> URL { base.appending(path: "Covers/\(name)") }
    static func dropPhotos(except used: Set<String>) {
        for n in (try? FileManager.default.contentsOfDirectory(atPath: base.appending(path: "Covers").path)) ?? [] where n.hasPrefix("photo-") && !used.contains(n) { try? FileManager.default.removeItem(at: photo(n)) }
    }
    /// Songs of a list that is being moved from Spotify.
    static func move(_ id: UUID) -> URL { base.appending(path: "move-\(id).json") }
    static func heard(_ name: String) -> URL { base.appending(path: "heard-\(name).json") }
    static var state: URL { base.appending(path: "state.json") }
    static var discover: URL { base.appending(path: "discover.json") }
    /// Track ids with a finished audio file.
    static func present() -> Set<String> {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: base.appending(path: "Audio").path)) ?? []
        return Set(names.map { ($0 as NSString).deletingPathExtension })
    }
    static func size(_ u: URL) -> Int { (try? FileManager.default.attributesOfItem(atPath: u.path)[.size] as? Int) ?? 0 }
}

/// Brings songs from YouTube. iOS keeps these going while Keeps is in the background or closed.
/// A song is fetched in pieces of at most 10 MB. Finished pieces survive a failure, so nothing is fetched twice.
final class Downloads: NSObject, URLSessionDownloadDelegate {
    static let shared = Downloads()
    static let piece = 10 << 20
    var finishedEvents: (() -> Void)?
    /// (track id, progress 0...1). Called on the main thread.
    var onProgress: ((String, Double) -> Void)?
    /// (track id, nil when it worked, otherwise what went wrong). Called on the main thread.
    var onDone: ((String, Trouble?) -> Void)?

    private var written: [String: [Int: Int64]] = [:]
    private var reported = Set<String>()

    private lazy var session: URLSession = {
        let c = URLSessionConfiguration.background(withIdentifier: "app.keeps.youtube")
        c.isDiscretionary = false
        c.sessionSendsLaunchEvents = true
        c.httpMaximumConnectionsPerHost = 3
        c.timeoutIntervalForResource = 5 * 3600
        return URLSession(configuration: c, delegate: self, delegateQueue: .main)
    }()

    /// What a task is for, kept in its description so it survives the app being closed.
    private struct Job {
        var id: String, index: Int, size: Int
        var text: String { "\(id)|\(index)|\(size)" }
        init(_ id: String, _ index: Int, _ size: Int) { self.id = id; self.index = index; self.size = size }
        init?(_ t: URLSessionTask) {
            let p = (t.taskDescription ?? "").split(separator: "|").map(String.init)
            guard p.count == 3, let i = Int(p[1]), let s = Int(p[2]) else { return nil }
            self.init(p[0], i, s)
        }
        var from: Int { index * Downloads.piece }
        var to: Int { min(size, from + Downloads.piece) }
        var file: URL { Files.base.appending(path: "Parts/\(id).\(size).\(index)") }
        var ready: Bool { Files.size(file) == to - from }
        static func all(_ id: String, _ size: Int) -> [Job] { (0..<max(1, (size + Downloads.piece - 1) / Downloads.piece)).map { Job(id, $0, size) } }
    }

    func wake() { _ = session }
    func running() async -> Set<String> { Set(await session.allTasks.compactMap { Job($0)?.id }) }

    func start(_ id: String, _ s: YouTubeClient.Stream) {
        reported.remove(id); written[id] = [:]
        let jobs = Job.all(id, s.size)
        for j in jobs {
            if j.ready { written[id]?[j.index] = Int64(j.to - j.from); continue }
            let t = session.downloadTask(with: YouTubeClient.request(s, from: j.from, to: j.to))
            t.taskDescription = j.text
            t.countOfBytesClientExpectsToReceive = Int64(j.to - j.from)
            t.resume()
        }
        if jobs.allSatisfy(\.ready) { finish(jobs) }
    }

    /// Fetches a song at once over an ordinary connection, for playing it now. iOS may hold background downloads back.
    func now(_ id: String, _ s: YouTubeClient.Stream) async throws {
        let jobs = Job.all(id, s.size)
        for j in jobs where !j.ready {
            do {
                let (tmp, a) = try await URLSession.shared.download(for: YouTubeClient.request(s, from: j.from, to: j.to))
                if let t = Self.keep(tmp, (a as? HTTPURLResponse)?.statusCode ?? 0, j) { throw t }
            } catch is URLError { throw Trouble(text: "No internet connection.", offline: true) }
        }
        if let t = await Task.detached(operation: { Self.join(jobs) }).value { throw t }
    }

    func cancel(_ id: String) {
        reported.insert(id)
        session.getAllTasks { $0.filter { Job($0)?.id == id }.forEach { $0.cancel() } }
    }

    func dropPieces(_ id: String) {
        let d = Files.base.appending(path: "Parts")
        for n in (try? FileManager.default.contentsOfDirectory(atPath: d.path)) ?? [] where n.hasPrefix(id + ".") { try? FileManager.default.removeItem(at: d.appending(path: n)) }
    }

    /// Stores a finished piece, but only if every byte is there.
    private static func keep(_ tmp: URL, _ code: Int, _ j: Job) -> Trouble? {
        guard code == 200, Files.size(tmp) == j.to - j.from else { return Trouble(text: "YouTube stopped the download. Keeps tries again.") }
        do {
            try? FileManager.default.removeItem(at: j.file)
            try FileManager.default.moveItem(at: tmp, to: j.file)
            return nil
        } catch { return Trouble(text: "This iPhone could not store the song. It may be full.", final: true) }
    }

    /// Puts the pieces together and checks that the result really plays before it counts as downloaded.
    private static func join(_ jobs: [Job]) -> Trouble? {
        guard let first = jobs.first else { return nil }
        let to = Files.audio(first.id), fm = FileManager.default
        do {
            if jobs.count > 1 {
                let h = try FileHandle(forWritingTo: first.file); defer { try? h.close() }
                try h.seekToEnd()
                for j in jobs.dropFirst() { try h.write(contentsOf: Data(contentsOf: j.file, options: .mappedIfSafe)) }
            }
            defer { for j in jobs { try? fm.removeItem(at: j.file) } }
            guard Files.size(first.file) == first.size, let p = try? AVAudioPlayer(contentsOf: first.file, fileTypeHint: AVFileType.m4a.rawValue), p.duration > 0 else {
                return Trouble(text: "The download was damaged. Keeps tries again.")
            }
            try? fm.removeItem(at: to)
            try fm.moveItem(at: first.file, to: to)
            try? fm.setAttributes([.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication], ofItemAtPath: to.path)
            return nil
        } catch { return Trouble(text: "This iPhone could not store the song. It may be full.", final: true) }
    }

    private func finish(_ jobs: [Job]) {
        guard let id = jobs.first?.id, reported.insert(id).inserted else { return }
        written[id] = nil
        onDone?(id, Self.join(jobs))
    }

    private func fail(_ id: String, _ t: Trouble) {
        guard !reported.contains(id) else { return }
        cancel(id); written[id] = nil
        onDone?(id, t)
    }

    func urlSession(_ s: URLSession, downloadTask t: URLSessionDownloadTask, didWriteData _: Int64, totalBytesWritten w: Int64, totalBytesExpectedToWrite _: Int64) {
        guard let j = Job(t), !reported.contains(j.id) else { return }
        written[j.id, default: [:]][j.index] = w
        onProgress?(j.id, min(1, Double(written[j.id]!.values.reduce(0, +)) / Double(max(1, j.size))))
    }

    func urlSession(_ s: URLSession, downloadTask t: URLSessionDownloadTask, didFinishDownloadingTo tmp: URL) {
        guard let j = Job(t), !reported.contains(j.id) else { return }
        if let problem = Self.keep(tmp, (t.response as? HTTPURLResponse)?.statusCode ?? 0, j) { fail(j.id, problem); return }
        let jobs = Job.all(j.id, j.size)
        if jobs.allSatisfy(\.ready) { finish(jobs) }
    }

    func urlSession(_ s: URLSession, task t: URLSessionTask, didCompleteWithError error: Error?) {
        guard let error, let j = Job(t) else { return }
        fail(j.id, Trouble(text: "The song did not finish downloading.", offline: (error as? URLError)?.code == .notConnectedToInternet))
    }

    func urlSessionDidFinishEvents(forBackgroundURLSession s: URLSession) { finishedEvents?(); finishedEvents = nil }
}
