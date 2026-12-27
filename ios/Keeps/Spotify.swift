import Foundation

/// Reads the song names from a shared Spotify link. Spotify's audio is locked, so the songs themselves come from YouTube.
///
/// The page is the small player Spotify offers for putting a playlist on a website. It needs no account and lists up to 100 songs.
enum Spotify {
    static let most = 100

    struct Page: Sendable { var title: String; var songs: [Item]; var cover: String? = nil }

    /// "playlist/…", "album/…" or "track/…" from any Spotify link, or nil.
    static func link(in text: String) -> String? {
        let pattern = #"(?:open\.spotify\.com/(?:intl-[a-z-]+/)?(?:embed/)?|spotify:)(playlist|album|track)[/:]([A-Za-z0-9]{22})(?![A-Za-z0-9])"#
        guard let re = try? NSRegularExpression(pattern: pattern), let m = re.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)),
              let kind = Range(m.range(at: 1), in: text), let id = Range(m.range(at: 2), in: text) else { return nil }
        return "\(text[kind])/\(text[id])"
    }

    /// Every different song link in a text, as "track/…". Spotify on a computer copies selected songs as one link per line.
    static func tracks(in text: String) -> [String] {
        // A text field may run the lines together, so the next link counts as an end too.
        let pattern = #"(?:open\.spotify\.com/(?:intl-[a-z-]+/)?track/|spotify:track:)([A-Za-z0-9]{22})(?=$|[^A-Za-z0-9]|https:|spotify:)"#
        guard let re = try? NSRegularExpression(pattern: pattern) else { return [] }
        var seen = Set<String>()
        return re.matches(in: text, range: NSRange(text.startIndex..., in: text))
            .compactMap { m in Range(m.range(at: 1), in: text).map { "track/\(text[$0])" } }.filter { seen.insert($0).inserted }
    }

    static func page(_ link: String) async throws -> Page {
        var base = "https://open.spotify.com"
        #if DEBUG
        if let s = ProcessInfo.processInfo.environment["KEEPS_YT"] { base = s }
        #endif
        var r = URLRequest(url: URL(string: "\(base)/embed/\(link)")!, timeoutInterval: 20)
        r.setValue("Mozilla/5.0 (Macintosh; Intel Mac OS X 15_7_3) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/26.0 Safari/605.1.15", forHTTPHeaderField: "User-Agent")
        let d: Data, code: Int
        do { let (x, a) = try await URLSession.shared.data(for: r); d = x; code = (a as? HTTPURLResponse)?.statusCode ?? 0 }
        catch let e as URLError { if e.code == .cancelled { throw CancellationError() }; throw Trouble(text: "No internet connection.", offline: true) }
        if let p = read(String(decoding: d, as: UTF8.self)), !p.songs.isEmpty { return p }
        if code == 429 || code >= 500 { throw Trouble(text: "Spotify did not answer. Keeps tries again.") }
        throw Trouble(text: "Spotify does not show this one. If it is your playlist, make it public in Spotify, then copy its link again.", final: true)
    }

    static func read(_ html: String) -> Page? {
        guard let a = html.range(of: #"<script id="__NEXT_DATA__"[^>]*>"#, options: .regularExpression), let b = html.range(of: "</script>", range: a.upperBound..<html.endIndex),
              var o = try? JSONSerialization.jsonObject(with: Data(html[a.upperBound..<b.lowerBound].utf8)) as? [String: Any] else { return nil }
        for k in ["props", "pageProps", "state", "data", "entity"] { guard let n = o[k] as? [String: Any] else { return nil }; o = n }
        func song(_ title: Any?, _ artist: String?, _ ms: Any?) -> Item? {
            guard let t = title as? String, !t.isEmpty else { return nil }
            let by = (artist ?? "").replacingOccurrences(of: "\u{A0}", with: " ")
            return Item(query: "\(by) \(t)", title: t, artist: by, duration: (ms as? Double).map { $0 / 1000 })
        }
        let name = o["name"] as? String ?? o["title"] as? String ?? "Spotify playlist"
        // The largest picture of the list. Where Spotify gives no size, it is about 300 wide.
        let shown = (o["visualIdentity"] as? [String: Any])?["image"] as? [[String: Any]] ?? []
        let plain = (o["coverArt"] as? [String: Any])?["sources"] as? [[String: Any]] ?? []
        func width(_ p: [String: Any]) -> Double { p["maxWidth"] as? Double ?? p["width"] as? Double ?? 300 }
        let cover = (shown + plain).filter { $0["url"] is String && width($0) >= 300 }.max { width($0) < width($1) }?["url"] as? String
        if let list = o["trackList"] as? [[String: Any]], !list.isEmpty {
            return Page(title: name, songs: list.filter { ($0["entityType"] as? String ?? "track") == "track" }.compactMap { song($0["title"], $0["subtitle"] as? String, $0["duration"]) }, cover: cover)
        }
        let by = (o["artists"] as? [[String: Any]] ?? []).compactMap { $0["name"] as? String }.joined(separator: ", ")
        return Page(title: name, songs: [song(o["name"], by, o["duration"])].compactMap { $0 }, cover: cover)
    }

    // MARK: Finding the same song on YouTube

    private static func words(_ s: String) -> Set<String> {
        let plain = s.replacingOccurrences(of: #"[\(\[].*?[\)\]]| - .*$"#, with: " ", options: .regularExpression)
        let all = { (x: String) in Set(x.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: nil).split { !$0.isLetter && !$0.isNumber }.map(String.init)) }
        let w = all(plain)
        return w.isEmpty ? all(s) : w
    }
    private static let versions = ["remix", "live", "cover", "karaoke", "instrumental", "acoustic", "sped", "slowed", "nightcore", "8d", "reverb"]
    private static func version(_ s: String) -> Set<String> {
        Set(s.lowercased().split { !$0.isLetter && !$0.isNumber }.map(String.init)).intersection(versions)
    }

    /// The best of what a search found, or nil when none is the same song. Name, artist, length and version all count.
    static func best(_ want: Item, _ found: [Item]) -> (item: Item, sure: Bool)? {
        let title = words(want.title), artist = words(want.artist), kind = version(want.title)
        var top: (item: Item, score: Double)?
        for f in found.prefix(12) where f.videoId != nil {
            let t = words(f.title), same = Double(title.intersection(t).count) / Double(max(1, title.union(t).count))
            let by = !artist.isDisjoint(with: words(f.artist).union(t))
            let off = want.duration.flatMap { w in f.duration.map { abs($0 - w) } }
            let inside = title.isSubset(of: t)
            guard same >= 0.3 || inside, by || (off ?? 99) <= 3 else { continue }
            let length = off.map { $0 <= 3 ? 1.5 : $0 <= 8 ? 1 : $0 <= 25 ? 0 : -1.5 } ?? 0.5
            let score = same * 3 + (by ? 2 : 0) + length - (version(f.title) == kind ? 0 : 1.5)
            if score > (top?.score ?? 1.9) { top = (f, score) }
        }
        return top.map { ($0.item, $0.score >= 4.5) }
    }
}
