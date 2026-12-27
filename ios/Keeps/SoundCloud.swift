import Foundation

/// Reads a song's name from a shared SoundCloud link. The song itself comes from YouTube:
/// SoundCloud only gives its audio to apps with a paid key, and forbids those to save it.
///
/// The name comes from the address SoundCloud offers for showing a song on a website. It needs no key.
enum SoundCloud {
    private static let notPeople: Set = ["discover", "search", "you", "stream", "charts", "upload", "pages", "settings", "people", "oembed", "tags", "jobs", "terms-of-use"]
    private static let notSongs: Set = ["tracks", "albums", "likes", "reposts", "followers", "following", "popular-tracks", "comments", "spotlight", "toptracks"]

    /// The address of the song in any SoundCloud link, or nil.
    static func link(in text: String) -> String? {
        if let r = text.range(of: #"on\.soundcloud\.com/[A-Za-z0-9]+"#, options: .regularExpression) { return String(text[r]) }
        guard let r = text.range(of: #"(?<![\w.])(www\.|m\.)?soundcloud\.com/[\w-]+/[\w-]+(/[\w-]+)?"#, options: .regularExpression) else { return nil }
        let p = text[r].split(separator: "/").dropFirst().map(String.init)
        return notPeople.contains(p[0]) || notSongs.contains(p[1]) ? nil : "soundcloud.com/" + p.joined(separator: "/")
    }

    /// The song's title and artist.
    static func song(_ link: String) async throws -> Item {
        var link = link
        if link.hasPrefix("on.") {
            // The short link of the Share button leads to the full one.
            let (_, a) = try await get(URL(string: "https://" + link)!)
            guard let full = a.url.flatMap({ self.link(in: $0.absoluteString) }), !full.hasPrefix("on.") else { throw Trouble(text: "This SoundCloud link does not lead to a song.", final: true) }
            link = full
        }
        guard !link.contains("/sets/") else { throw Trouble(text: "This is a SoundCloud playlist. Keeps can only save single songs from SoundCloud, so copy the link of a song.", final: true) }
        var base = "https://soundcloud.com"
        #if DEBUG
        if let s = ProcessInfo.processInfo.environment["KEEPS_YT"] { base = s }
        #endif
        var u = URLComponents(string: base + "/oembed")!
        u.queryItems = [URLQueryItem(name: "format", value: "json"), URLQueryItem(name: "url", value: "https://" + link)]
        let (d, a) = try await get(u.url!)
        if let i = read(d) { return i }
        if a.statusCode == 429 || a.statusCode >= 500 { throw Trouble(text: "SoundCloud did not answer. Keeps tries again.") }
        throw Trouble(text: "SoundCloud does not show this song. It may be private or taken down.", final: true)
    }

    private static func get(_ u: URL) async throws -> (Data, HTTPURLResponse) {
        do {
            let (d, a) = try await URLSession.shared.data(for: URLRequest(url: u, timeoutInterval: 20))
            guard let a = a as? HTTPURLResponse else { throw Trouble(text: "SoundCloud did not answer. Keeps tries again.") }
            return (d, a)
        } catch let e as URLError { if e.code == .cancelled { throw CancellationError() }; throw Trouble(text: "No internet connection.", offline: true) }
    }

    /// "Title by Uploader". When an uploader wrote "Artist - Title", that artist counts.
    static func read(_ d: Data) -> Item? {
        guard let o = try? JSONSerialization.jsonObject(with: d) as? [String: Any], var title = o["title"] as? String, !title.isEmpty else { return nil }
        var artist = o["author_name"] as? String ?? ""
        if !artist.isEmpty, title.hasSuffix(" by " + artist) { title.removeLast(4 + artist.count) }
        if let r = title.range(of: #"\s+[-–—]\s+"#, options: .regularExpression) {
            let a = String(title[..<r.lowerBound]), b = String(title[r.upperBound...])
            if !a.isEmpty, !b.isEmpty, a.count < 60 { artist = a; title = b }
        }
        return Item(query: "\(artist) \(title)", title: title, artist: artist)
    }
}
