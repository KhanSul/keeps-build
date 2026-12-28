import Foundation
import UIKit

/// Talks to YouTube directly from the phone. Nothing sits in between: no server, no other app, no library.
///
/// How it works, measured on 2026-12-27:
/// - `routes` are the ways YouTube hands out plain audio links. The second also covers videos made for kids.
/// - A request needs an anonymous session id. About one in three gets only the first megabyte of any song.
///   Asking for a song's last bytes tells the two apart, so a bad session is swapped before downloading.
///   A good one stays good and is kept.
/// - Pieces over about 10 MB are slowed to a crawl, so `Downloads` never asks for more at once.
/// - For listening without saving there is `live`, the streaming list Safari would use.
actor YouTubeClient {
    static let shared = YouTubeClient()

    struct Stream: Sendable { var url: String; var size: Int; var agent: String; var seconds: Double }
    struct Live: Sendable { var url: URL; var manifest: Manifest; var seconds: Double }

    private struct Route { var number: Int; var host = "www.youtube.com"; var agent: String; var client: [String: String] }
    private static let safari = "Mozilla/5.0 (Macintosh; Intel Mac OS X 15_7_3) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/26.0 Safari/605.1.15"
    private static let routes = [
        Route(number: 101, agent: safari, client: ["clientName": "VISIONOS", "clientVersion": "1.02", "deviceMake": "Apple",
            "deviceModel": "RealityDevice17,1", "osName": "visionOS", "osVersion": "26.5.23O471"]),
        Route(number: 92, agent: "com.google.ios.youtubeproducer/0.147.945 (iPhone16,2; U; CPU iOS 18_3_2 like Mac OS X;)",
            client: ["clientName": "IOS_PRODUCER", "clientVersion": "0.147.945", "deviceMake": "Apple",
            "deviceModel": "iPhone16,2", "osName": "iPhone", "osVersion": "18.3.2.22D82"]),
    ]
    private static let music = Route(number: 67, host: "music.youtube.com", agent: safari, client: ["clientName": "WEB_REMIX", "clientVersion": "1.20261201.01.00"])

    private var visitor = UserDefaults.standard.string(forKey: "visitor")
    /// Kept while Keeps runs, so a list that was interrupted does not search again from the start.
    private var matches: [String: Item] = [:]
    /// Streaming lists, which YouTube honors for about six hours.
    private var lives: [String: (live: Live, at: Date)] = [:]
    private let web: URLSession = {
        let c = URLSessionConfiguration.ephemeral
        c.timeoutIntervalForRequest = 15; c.timeoutIntervalForResource = 40
        c.httpShouldSetCookies = false; c.urlCache = nil
        return URLSession(configuration: c)
    }()

    // MARK: Requests

    private func data(_ r: URLRequest) async throws -> (Data, Int) {
        do {
            let (d, a) = try await web.data(for: r)
            return (d, (a as? HTTPURLResponse)?.statusCode ?? 0)
        } catch let e as URLError {
            if e.code == .cancelled { throw CancellationError() }
            throw Trouble(text: "No internet connection.", offline: true)
        }
    }

    private func ask(_ route: Route, _ what: String, _ body: [String: Any], visitor: String?) async throws -> [String: Any] {
        var base = "https://\(route.host)"
        #if DEBUG
        if let s = ProcessInfo.processInfo.environment["KEEPS_YT"] { base = s }
        #endif
        var client: [String: Any] = route.client
        client["userAgent"] = route.agent; client["hl"] = "en"; client["gl"] = Locale.current.region?.identifier ?? "US"
        client["visitorData"] = visitor
        var r = URLRequest(url: URL(string: base + "/youtubei/v1/\(what)?prettyPrint=false")!)
        r.httpMethod = "POST"
        r.httpBody = try JSONSerialization.data(withJSONObject: body.merging(["context": ["client": client]]) { a, _ in a })
        for (k, v) in ["Content-Type": "application/json", "User-Agent": route.agent, "Origin": "https://" + route.host,
                       "X-YouTube-Client-Name": "\(route.number)", "X-YouTube-Client-Version": route.client["clientVersion"]!] { r.setValue(v, forHTTPHeaderField: k) }
        if let visitor { r.setValue(visitor, forHTTPHeaderField: "X-Goog-Visitor-Id") }
        let (d, code) = try await data(r)
        guard code == 200, let o = try? JSONSerialization.jsonObject(with: d) as? [String: Any] else {
            throw Trouble(text: code == 429 ? "YouTube asks to slow down. Keeps tries again soon." : "YouTube did not answer properly. Keeps tries again.", busy: code == 429)
        }
        return o
    }

    /// The current session, or a new one when `bad` is still the current one.
    private func session(replacing bad: String? = nil) async throws -> String {
        if let visitor, visitor != bad { return visitor }
        let o = try await ask(Self.routes[0], "visitor_id", [:], visitor: nil)
        guard let v = (o["responseContext"] as? [String: Any])?["visitorData"] as? String else { throw Trouble(text: "YouTube did not answer properly. Keeps tries again.") }
        visitor = v
        return v
    }

    // MARK: Audio

    /// A working audio link for a video. Links last hours, so this is asked right before downloading, never stored.
    /// With `video`, the picture alone, of at most that many lines.
    func stream(_ id: String, video: Int? = nil) async throws -> Stream {
        var trouble = Trouble(text: "YouTube has no \(video != nil ? "video" : "audio") for this one.", final: true)
        for route in Self.routes {
            var bad: String?
            tries: for _ in 0..<9 {
                try Task.checkCancellation()
                let v = try await session(replacing: bad)
                let o: [String: Any]
                switch try await open(id, route, v) {
                case .refused(let t): trouble = t; bad = v; continue tries
                case .no(let t): trouble = t; break tries
                case .yes(let answer): o = answer
                }
                let all = ((o["streamingData"] as? [String: Any])?["adaptiveFormats"] as? [[String: Any]] ?? []).filter { f in
                    guard (f["mimeType"] as? String)?.hasPrefix(video != nil ? "video/mp4; codecs=\"avc1" : "audio/mp4") == true, video.map({ most in Manifest.size(f["width"] as? Int ?? 0, f["height"] as? Int ?? 0) <= most }) ?? true else { return false }
                    return f["url"] is String && Int(f["contentLength"] as? String ?? "") != nil
                }
                func score(_ f: [String: Any]) -> Int {
                    // The original language first, untouched loudness next, then quality.
                    let track = f["audioTrack"] as? [String: Any]
                    return (track == nil || track?["audioIsDefault"] as? Bool == true ? 10_000_000 : 0) + (f["isDrc"] as? Bool == true ? 0 : 5_000_000) + (f["bitrate"] as? Int ?? 0)
                }
                guard let f = all.max(by: { score($0) < score($1) }), let url = f["url"] as? String, let size = Int(f["contentLength"] as? String ?? ""), size > 0 else { break tries }
                let s = Stream(url: url, size: size, agent: route.agent, seconds: (Double(f["approxDurationMs"] as? String ?? "") ?? 0) / 1000)
                if try await reachesEnd(s) { UserDefaults.standard.set(v, forKey: "visitor"); return s }
                trouble = Trouble(text: "YouTube is refusing this connection for now. Try again later or on another network.", busy: true)
                bad = v
            }
        }
        throw trouble
    }

    private enum Answer { case yes([String: Any]), refused(Trouble), no(Trouble) }
    /// What YouTube says when a video is opened by one of the routes.
    private func open(_ id: String, _ route: Route, _ visitor: String) async throws -> Answer {
        let o = try await ask(route, "player", ["videoId": id, "contentCheckOk": true, "racyCheckOk": true], visitor: visitor)
        let play = o["playabilityStatus"] as? [String: Any] ?? [:], details = o["videoDetails"] as? [String: Any] ?? [:]
        let status = play["status"] as? String ?? "", reason = play["reason"] as? String ?? ""
        if details["isLive"] as? Bool == true { throw Trouble(text: "This is a live stream. It can be saved once it has ended.", final: true) }
        if status == "OK" { return .yes(o) }
        if reason.localizedCaseInsensitiveContains("bot") { return .refused(Trouble(text: "YouTube is refusing this connection for now. Try again later or on another network.", busy: true)) }
        if reason.localizedCaseInsensitiveContains("age") || reason.localizedCaseInsensitiveContains("inappropriate") { throw Trouble(text: "YouTube only plays this one after an age check, so Keeps can't.", final: true) }
        return .no(Trouble(text: reason.isEmpty ? "YouTube does not offer this one." : "YouTube says: \(reason)", final: true))
    }

    /// For playing at once, without saving.
    func live(_ id: String) async throws -> Live {
        if let l = lives[id], l.at.timeIntervalSinceNow > -3 * 3600 { return l.live }
        var trouble = Trouble(text: "YouTube has no stream of this one.", final: true)
        for route in Self.routes {
            var bad: String?
            tries: for _ in 0..<4 {
                try Task.checkCancellation()
                let v = try await session(replacing: bad)
                switch try await open(id, route, v) {
                case .refused(let t): trouble = t; bad = v; continue tries
                case .no(let t): trouble = t; break tries
                case .yes(let o):
                    guard let s = (o["streamingData"] as? [String: Any])?["hlsManifestUrl"] as? String, let url = URL(string: s) else { break tries }
                    let (d, code) = try await data(URLRequest(url: url))
                    guard code == 200, let m = Manifest(String(decoding: d, as: UTF8.self)) else { bad = v; continue tries }
                    let l = Live(url: url, manifest: m, seconds: Double((o["videoDetails"] as? [String: Any])?["lengthSeconds"] as? String ?? "") ?? 0)
                    lives[id] = (l, Date())
                    return l
                }
            }
        }
        throw trouble
    }

    /// A stream broke off, so its link may have run out, or belongs to the network used before.
    func forgetLive() { lives = [:] }

    private func reachesEnd(_ s: Stream) async throws -> Bool {
        let (d, code) = try await data(Self.request(s, from: max(0, s.size - 1024), to: s.size))
        return code == 200 && d.count == min(1024, s.size)
    }

    /// Bytes `from` up to, not including, `to`.
    static func request(_ s: Stream, from: Int, to: Int) -> URLRequest {
        var r = URLRequest(url: URL(string: s.url + "&range=\(from)-\(to - 1)")!)
        r.setValue(s.agent, forHTTPHeaderField: "User-Agent")
        return r
    }

    // MARK: Names, search and suggestions

    /// Title, artist and cover of one video.
    func info(_ id: String) async throws -> Item {
        let items = (try? await radio(id)) ?? []
        if let i = items.first(where: { $0.videoId == id }) { return i }
        // YouTube Music does not know it, so take what the video itself says.
        let o = try await ask(Self.routes[0], "player", ["videoId": id], visitor: try await session())
        guard let d = o["videoDetails"] as? [String: Any], let t = d["title"] as? String else {
            throw Trouble(text: "YouTube says: \((o["playabilityStatus"] as? [String: Any])?["reason"] as? String ?? "This video is not available")", final: true)
        }
        return Self.tidy(Item(videoId: id, title: t, artist: d["author"] as? String ?? "", duration: Double(d["lengthSeconds"] as? String ?? ""), art: Self.thumb(id)))
    }

    /// The song itself first, then songs that go well with it.
    func radio(_ id: String) async throws -> [Item] {
        let o = try await ask(Self.music, "next", ["videoId": id, "playlistId": "RDAMVM" + id, "isAudioOnly": true], visitor: visitor)
        return Self.unique(Self.find("playlistPanelVideoRenderer", in: o).compactMap { x in
            guard let v = x["videoId"] as? String, let t = Self.runs(x["title"]).first else { return nil }
            return Self.item(v, t, Self.runs(x["longBylineText"]) + Self.runs(x["lengthText"]), x["thumbnail"])
        })
    }

    func search(_ q: String) async throws -> [Item] {
        // Songs first; then everything, so covers, remixes and rare uploads are found too.
        async let songs = ask(Self.music, "search", ["query": q, "params": "EgWKAQIIAWoKEAkQBRAKEAMQBA=="], visitor: visitor)
        async let all = ask(Self.music, "search", ["query": q], visitor: visitor)
        let a = try await songs, b = try? await all
        return Self.unique(Array(Self.rows(a).prefix(8)) + Self.rows(b ?? [:]))
    }

    /// The same song on YouTube, or nil when it is not there. Album songs first, then everything.
    func match(_ want: Item) async throws -> Item? {
        if let v = matches[want.id] { return v }
        let q = want.query ?? "\(want.artist) \(want.title)"
        var got = Spotify.best(want, Self.rows(try await ask(Self.music, "search", ["query": q, "params": "EgWKAQIIAWoKEAkQBRAKEAMQBA=="], visitor: visitor)))
        if got?.sure != true, let more = Spotify.best(want, Self.rows(try await ask(Self.music, "search", ["query": q], visitor: visitor))), got == nil || more.sure { got = more }
        if let i = got?.item { matches[want.id] = i }
        return got?.item
    }

    /// The video that belongs to a song. A song from an album has only a still picture, so its music video is looked up.
    func video(of t: Track) async throws -> String {
        guard let own = t.videoId else { throw Trouble(text: "This song has no YouTube link.", final: true) }
        if t.art?.contains("ytimg.com") == true { return own }
        let o = try await ask(Self.music, "search", ["query": "\(t.artist) \(t.title)", "params": "EgWKAQIQAWoKEAkQBRAKEAMQBA=="], visitor: visitor)
        let official = Self.find(Self.listRow, in: o).filter { Self.strings("musicVideoType", in: $0).contains("MUSIC_VIDEO_TYPE_OMV") }.map { [Self.listRow: $0] }
        let want = Item(title: t.title, artist: t.artist, duration: t.duration)
        guard let v = (Spotify.best(want, Self.rows(official)) ?? Spotify.best(want, Self.rows(o)))?.item.videoId else { throw Trouble(text: "YouTube has no video of this song.", final: true) }
        return v
    }

    // MARK: Artists and albums

    struct Found: Sendable { var artists: [Artist]; var albums: [Album]; var songs: [Item] }
    struct ArtistPage: Sendable { var songs: [Item]; var albums: [Album]; var singles: [Album]; var alike: [Artist] }

    func everything(_ q: String) async throws -> Found {
        async let artists = self.artists(q)
        async let albums = ask(Self.music, "search", ["query": q, "params": "EgWKAQIYAWoKEAkQBRAKEAMQBA=="], visitor: visitor)
        async let songs = search(q)
        return try await Found(artists: Array(artists.prefix(6)), albums: Self.albums(albums), songs: songs)
    }

    func artists(_ name: String) async throws -> [Artist] {
        Self.artists(try await ask(Self.music, "search", ["query": name, "params": "EgWKAQIgAWoKEAkQBRAKEAMQBA=="], visitor: visitor))
    }

    func artist(_ a: Artist) async throws -> ArtistPage {
        let o = try await ask(Self.music, "browse", ["browseId": a.id], visitor: visitor)
        var page = ArtistPage(songs: Self.unique(Self.rows(Self.find("musicShelfRenderer", in: o).first ?? [:])), albums: [], singles: [], alike: [])
        for part in Self.find("musicCarouselShelfRenderer", in: o) {
            let head = Self.find("musicCarouselShelfBasicHeaderRenderer", in: part).first ?? [:]
            switch Self.runs(head["title"]).joined() {
            case "Albums": page.albums = await all(part, head, a.name)
            case "Singles & EPs", "Singles": page.singles = await all(part, head, a.name)
            case "Fans might also like": page.alike = Self.artists(part)
            default: break
            }
        }
        return page
    }

    /// The page shows ten. The rest is behind its More button.
    private func all(_ part: [String: Any], _ head: [String: Any], _ by: String) async -> [Album] {
        let few = Self.albums(part, by: by)
        guard let more = Self.find("browseEndpoint", in: head["moreContentButton"] ?? [:]).first, let id = more["browseId"] as? String,
              let o = try? await ask(Self.music, "browse", ["browseId": id, "params": more["params"] as? String ?? ""], visitor: visitor) else { return few }
        let many = Self.albums(o, by: by)
        return many.count > few.count ? many : few
    }

    func charts() async throws -> [Item] {
        let country = Locale.current.region?.identifier ?? "US"
        let o = try await ask(Self.music, "browse", ["browseId": "FEmusic_charts", "formData": ["selectedValues": [country]]], visitor: visitor)
        guard let list = Self.strings("browseId", in: o).first(where: { $0.hasPrefix("VL") }) else { return [] }
        return Self.unique(Self.rows(try await ask(Self.music, "browse", ["browseId": list], visitor: visitor)))
    }

    /// Songs of a genre. Without a playlist kept for it, one that YouTube Music or its listeners made and named after it.
    func genre(_ name: String) async throws -> [Item] {
        if let known = Taste.list(name) { do { return try await list(known).items } catch let t as Trouble { if !t.final { throw t } } }
        func plain(_ s: String) -> String { s.lowercased().filter { $0.isLetter || $0.isNumber } }
        var any: String?
        for kind in ["EgeKAQQoADgBahIQBBADEAUQCRAKEBUQEBAOEBE%3D", "EgeKAQQoAEABahIQBBADEAUQCRAKEBUQEBAOEBE%3D"] {   // YouTube Music's own playlists, then everyone's
            let o = try await ask(Self.music, "search", ["query": name, "params": kind], visitor: visitor)
            let lists = Self.find(Self.listRow, in: o).map { (id: Self.target($0), title: Self.columns($0).first?.joined() ?? "") }.filter { $0.id.hasPrefix("VL") }
            for l in lists.filter({ plain($0.title).contains(plain(name)) }).prefix(3) {
                if let items = try? await list(String(l.id.dropFirst(2))).items, items.count >= 8 { return items }
            }
            any = lists.first?.id
        }
        guard let any else { return [] }
        return try await list(String(any.dropFirst(2))).items
    }

    struct List: Sendable { var title: String; var items: [Item] }

    /// Every song of a playlist or album. YouTube hands out 100 at a time. The mark for the next 100 is inside the song shelf;
    /// marks elsewhere on the page lead to suggestions.
    func list(_ id: String) async throws -> List {
        var o = try await ask(Self.music, "browse", ["browseId": "VL" + id], visitor: visitor)
        let first = o
        let head = Self.find("musicResponsiveHeaderRenderer", in: o).first ?? [:]
        var shelf: Any? = Self.find("musicPlaylistShelfRenderer", in: o).first, items: [Item] = [], used = Set<String>()
        while let s = shelf {
            items += Self.rows(s)
            guard let next = Self.find("continuationCommand", in: s).compactMap({ $0["token"] as? String }).last, used.insert(next).inserted, used.count < 60 else { break }
            o = try await ask(Self.music, "browse", ["continuation": next], visitor: visitor)
            shelf = Self.find("appendContinuationItemsAction", in: o).first
        }
        guard !items.isEmpty else { throw Trouble(text: "This playlist is private or empty. On YouTube, set it to Unlisted or Public, then copy its link again.", final: true) }
        var title = Self.runs(head["title"]).joined()
        // An album comes without its name, but every song in it says which album it is from.
        if title.isEmpty, let row = Self.find(Self.listRow, in: first).first, let album = Self.columns(row).dropFirst(2).first { title = album.joined() }
        return List(title: title.isEmpty ? "YouTube playlist" : title, items: Self.unique(items))
    }

    /// The cover picture, square.
    func cover(_ item: Item) async -> Data? {
        var urls = [String]()
        if let a = item.art, !a.contains("ytimg.com") { urls.append(a.replacingOccurrences(of: #"=w\d+-h\d+"#, with: "=w600-h600", options: .regularExpression)) }
        if let v = item.videoId { urls += ["maxresdefault", "hq720", "hqdefault"].map { "https://i.ytimg.com/vi/\(v)/\($0).jpg" } }
        for u in urls {
            guard let url = URL(string: u), let (d, code) = try? await data(URLRequest(url: url)), code == 200, let img = UIImage(data: d), let cg = img.cgImage else { continue }
            let w = CGFloat(cg.width), h = CGFloat(cg.height)
            // The smallest size has black bars above and below.
            let side = min(w, u.contains("hqdefault") ? w * 9 / 16 : h)
            guard let cut = cg.cropping(to: CGRect(x: (w - side) / 2, y: (h - side) / 2, width: side, height: side)) else { continue }
            let to = min(side, 720), f = UIGraphicsImageRendererFormat(); f.scale = 1; f.opaque = true
            return UIGraphicsImageRenderer(size: CGSize(width: to, height: to), format: f).jpegData(withCompressionQuality: 0.88) { _ in UIImage(cgImage: cut).draw(in: CGRect(x: 0, y: 0, width: to, height: to)) }
        }
        return nil
    }

    // MARK: Reading YouTube's replies. Its layout changes often, so look for the pieces wherever they are.

    private static func find(_ key: String, in o: Any) -> [[String: Any]] {
        if let d = o as? [String: Any] { return d.flatMap { k, v in k == key ? [v as? [String: Any] ?? [:]] : find(key, in: v) } }
        if let a = o as? [Any] { return a.flatMap { find(key, in: $0) } }
        return []
    }
    private static func strings(_ key: String, in o: Any) -> [String] {
        if let d = o as? [String: Any] { return d.sorted { $0.key < $1.key }.flatMap { k, v in (k == key ? [v as? String].compactMap { $0 } : []) + strings(key, in: v) } }
        if let a = o as? [Any] { return a.flatMap { strings(key, in: $0) } }
        return []
    }
    private static func runs(_ o: Any?) -> [String] { ((o as? [String: Any])?["runs"] as? [[String: Any]] ?? []).compactMap { $0["text"] as? String } }

    private static let listRow = "musicResponsiveListItemRenderer"
    private static func columns(_ x: [String: Any]) -> [[String]] {
        (x["flexColumns"] as? [Any] ?? []).map { runs(find("musicResponsiveListItemFlexColumnRenderer", in: $0).first?["text"]) }
    }
    /// The page a row or tile opens.
    private static func target(_ x: [String: Any]) -> String {
        ((x["navigationEndpoint"] as? [String: Any])?["browseEndpoint"] as? [String: Any])?["browseId"] as? String ?? ""
    }

    /// Albums come as rows in a search and as tiles on an artist's page.
    private static func albums(_ o: Any, by: String = "") -> [Album] {
        func album(_ x: [String: Any], _ title: String?, _ rest: [String]) -> Album? {
            guard let title, let list = strings("playlistId", in: x).first(where: { $0.hasPrefix("OLAK5uy_") }) else { return nil }
            let parts = rest.split(separator: " • ").map { $0.joined() }
            return Album(list: list, title: title, artist: by.isEmpty && parts.count > 1 ? parts[1] : by,
                         year: parts.last { $0.range(of: #"^\d{4}$"#, options: .regularExpression) != nil }, art: strings("url", in: x["thumbnail"] ?? x["thumbnailRenderer"] ?? [:]).last)
        }
        let found: [Album] = find(listRow, in: o).compactMap { x in let c = columns(x); return album(x, c.first?.first, c.dropFirst().first ?? []) }
            + find("musicTwoRowItemRenderer", in: o).compactMap { x in album(x, runs(x["title"]).first, runs(x["subtitle"])) }
        var seen = Set<String>()
        return found.filter { seen.insert($0.id).inserted }
    }

    private static func artists(_ o: Any) -> [Artist] {
        let rows: [([String: Any], String?)] = find(listRow, in: o).map { ($0, columns($0).first?.first) } + find("musicTwoRowItemRenderer", in: o).map { ($0, runs($0["title"]).first) }
        return rows.compactMap { x, name in
            guard let name, target(x).hasPrefix("UC") else { return nil }
            return Artist(id: target(x), name: name, art: strings("url", in: x["thumbnail"] ?? x["thumbnailRenderer"] ?? [:]).last)
        }
    }

    private static func rows(_ o: Any) -> [Item] {
        find(listRow, in: o).compactMap { x in
            let columns = Self.columns(x)
            guard let v = (x["playlistItemData"] as? [String: Any])?["videoId"] as? String, let t = columns.first?.first else { return nil }
            var rest = columns.dropFirst().flatMap { $0 + [" • "] } + find("musicResponsiveListItemFixedColumnRenderer", in: x["fixedColumns"] ?? [:]).flatMap { runs($0["text"]) }
            if let kind = rest.first, ["Song", "Video"].contains(kind) { rest.removeFirst(min(2, rest.count)) }
            else if rest.first == "Episode" || rest.first == "Podcast" { return nil }
            return item(v, t, rest, x["thumbnail"])
        }
    }

    private static func item(_ id: String, _ title: String, _ rest: [String], _ thumbnail: Any?) -> Item {
        let artist = rest.prefix { $0 != " • " }.joined()
        let length = rest.last { $0.range(of: #"^(\d+:)?\d?\d:\d\d$"#, options: .regularExpression) != nil }
        let seconds = length.map { $0.split(separator: ":").reduce(0.0) { $0 * 60 + (Double($1) ?? 0) } }
        let art = strings("url", in: thumbnail ?? [:]).last
        return tidy(Item(videoId: id, title: title, artist: artist.trimmingCharacters(in: .whitespaces), duration: seconds, art: art ?? thumb(id)))
    }

    private static func thumb(_ id: String) -> String { "https://i.ytimg.com/vi/\(id)/mqdefault.jpg" }

    /// "Artist - Song (Official Video)" becomes its parts. Real album songs already have clean names.
    static func tidy(_ i: Item) -> Item {
        guard i.art?.contains("ytimg.com") != false else { return i }
        var i = i
        let junk = #"\s*[\(\[][^\)\]]*\b(official|video|audio|lyrics?|visuali[sz]er|hd|hq|4k|m/?v|клип|текст|премьера)\b[^\)\]]*[\)\]]"#
        let t = i.title.replacingOccurrences(of: junk, with: "", options: [.regularExpression, .caseInsensitive]).trimmingCharacters(in: .whitespaces)
        if !t.isEmpty { i.title = t }
        if let r = i.title.range(of: #"\s+[-–—]\s+"#, options: .regularExpression) {
            let a = String(i.title[..<r.lowerBound]), b = String(i.title[r.upperBound...])
            if !a.isEmpty, !b.isEmpty, a.count < 60 { i.artist = a; i.title = b }
        }
        return i
    }

    private static func unique(_ items: [Item]) -> [Item] {
        var seen = Set<String>()
        return items.filter { seen.insert($0.id).inserted }
    }
}
