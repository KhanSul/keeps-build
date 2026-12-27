import Foundation

/// Reads the files in a zip archive. iOS has no call of its own for that.
/// shortcut: no archives above 4 GB or with a password. Spotify's are far smaller and have none.
enum Zip {
    static func files(_ d: Data) -> [(name: String, data: Data)] {
        let b = [UInt8](d)
        func n(_ at: Int, _ size: Int) -> Int? { at >= 0 && at + size <= b.count ? (0..<size).reduce(0) { $0 | Int(b[at + $1]) << (8 * $1) } : nil }
        guard let end = stride(from: b.count - 22, through: max(0, b.count - 65_557), by: -1).first(where: { n($0, 4) == 0x0605_4b50 }),
              let count = n(end + 10, 2), var at = n(end + 16, 4) else { return [] }
        var out: [(name: String, data: Data)] = []
        for _ in 0..<count {
            guard n(at, 4) == 0x0201_4b50, let way = n(at + 10, 2), let packed = n(at + 20, 4), let size = n(at + 24, 4),
                  let name = n(at + 28, 2), let extra = n(at + 30, 2), let note = n(at + 32, 2), let place = n(at + 42, 4), at + 46 + name <= b.count,
                  let a = n(place + 26, 2), let e = n(place + 28, 2) else { break }
            let title = String(decoding: b[at + 46..<at + 46 + name], as: UTF8.self), from = place + 30 + a + e
            at += 46 + name + extra + note
            guard title.hasSuffix(".json"), from + packed <= b.count else { continue }
            let raw = Data(b[from..<from + packed])
            if way == 0 { out.append((name: title, data: raw)) }
            else if way == 8, let u = try? (raw as NSData).decompressed(using: .zlib) as Data, u.count == size { out.append((name: title, data: u)) }
        }
        return out
    }
}

/// One time a song was heard. `p` marks the part that counts as a play: half a minute or more, once per time.
struct Listen: Codable, Hashable, Sendable {
    var at: Double
    var s: Int
    var t: String
    var a: String
    var p: Bool
}

/// What someone's own Spotify data holds. Told apart by what is inside, not by file name, because Spotify renames them now and then.
struct SpotifyData: Sendable {
    struct List: Identifiable, Sendable { var name: String; var songs: [Item]; var id: String { name } }
    var lists: [List] = []
    var liked: [Item] = []
    var albums: [Item] = []
    /// The last twelve months, and everything since the account began. Spotify sends them apart, and they overlap.
    var year: [Listen] = []
    var all: [Listen] = []
    var empty: Bool { lists.isEmpty && liked.isEmpty && albums.isEmpty && year.isEmpty && all.isEmpty }

    static func song(_ t: Any?, _ a: Any?) -> Item? {
        guard let t = t as? String, let a = a as? String, !t.isEmpty, !a.isEmpty else { return nil }
        return Item(query: "\(a) \(t)", title: t, artist: a)
    }

    mutating func read(_ d: Data) {
        guard let o = try? JSONSerialization.jsonObject(with: d) else { return }
        if let o = o as? [String: Any] {
            for p in o["playlists"] as? [[String: Any]] ?? [] {
                let songs = (p["items"] as? [[String: Any]] ?? []).compactMap { $0["track"] as? [String: Any] }.compactMap { Self.song($0["trackName"], $0["artistName"]) }
                let plain = p["name"] as? String ?? "Playlist"
                var name = plain, n = 2
                while lists.contains(where: { $0.name == name }) { name = "\(plain) \(n)"; n += 1 }
                if !songs.isEmpty { lists.append(List(name: name, songs: songs)) }
            }
            if o["playlists"] == nil {
                liked += (o["tracks"] as? [[String: Any]] ?? []).compactMap { Self.song($0["track"], $0["artist"]) }
                albums += (o["albums"] as? [[String: Any]] ?? []).compactMap { Self.song($0["album"], $0["artist"]) }
            }
        } else if let o = o as? [[String: Any]] {
            for e in o {
                if let ms = e["msPlayed"] as? Int, let w = e["endTime"] as? String, let at = Self.when(w), let i = Self.song(e["trackName"], e["artistName"]) {
                    year.append(Listen(at: at, s: ms / 1000, t: i.title, a: i.artist, p: ms >= 30_000))
                } else if let ms = e["ms_played"] as? Int, let w = e["ts"] as? String, let at = Self.when(w),
                          let i = Self.song(e["master_metadata_track_name"], e["master_metadata_album_artist_name"]) {
                    all.append(Listen(at: at, s: ms / 1000, t: i.title, a: i.artist, p: ms >= 30_000))
                }
            }
        }
    }

    /// "2026-03-01 18:05" or "2026-03-01T18:05:09Z", both in universal time. By hand, because there can be hundreds of thousands.
    static func when(_ s: String) -> Double? {
        let n = s.split { !$0.isNumber }.compactMap { Int($0) }
        guard n.count >= 5, (1...12).contains(n[1]), (1...31).contains(n[2]) else { return nil }
        let y = n[1] > 2 ? n[0] : n[0] - 1, m = (n[1] + 9) % 12
        let days = 365 * y + y / 4 - y / 100 + y / 400 + (153 * m + 2) / 5 + n[2] - 1 - 719_468
        return Double(days * 86400 + n[3] * 3600 + n[4] * 60 + (n.count > 5 ? n[5] : 0))
    }
}

/// A year of listening, added up.
struct Year: Sendable {
    struct Top: Identifiable, Sendable { var id: String; var title: String; var artist: String; var plays: Int; var seconds: Int }
    var year: Int
    var seconds = 0
    var plays = 0
    var songs: [Top] = []
    var artists: [Top] = []
    /// Minutes in each month.
    var months = [Int](repeating: 0, count: 12)
    var minutes: Int { seconds / 60 }

    /// The first name of several, so one artist's songs with guests count for that artist.
    static func lead(_ a: String) -> String { Artists.key(a.components(separatedBy: ", ")[0]) }
    static func key(_ t: String, _ a: String) -> String { lead(a) + "|" + Artists.key(t) }

    init(_ year: Int, _ listens: [Listen], _ calendar: Calendar = .current) {
        self.year = year
        let edges = (1...13).compactMap { calendar.date(from: DateComponents(year: year, month: $0, day: 1))?.timeIntervalSince1970 }
        guard edges.count == 13 else { return }
        var bySong: [String: Top] = [:], byArtist: [String: Top] = [:], names: [String: (song: String, artist: String)] = [:]
        for l in listens where l.at >= edges[0] && l.at < edges[12] {
            seconds += l.s; if l.p { plays += 1 }
            months[(edges.firstIndex { $0 > l.at } ?? 1) - 1] += l.s
            // Making names comparable is slow, and most songs come many times.
            let name = names[l.t + "\u{1}" + l.a] ?? (Self.key(l.t, l.a), Self.lead(l.a)), k = name.song, who = name.artist
            names[l.t + "\u{1}" + l.a] = name
            bySong[k, default: Top(id: k, title: l.t, artist: l.a, plays: 0, seconds: 0)].add(l)
            byArtist[who, default: Top(id: who, title: l.a, artist: "", plays: 0, seconds: 0)].add(l)
            // The shortest way the name was written is the artist alone. "Tyler, The Creator" stays whole.
            if let long = byArtist[who]?.title.count, l.a.count < long { byArtist[who]?.title = l.a }
        }
        months = months.map { $0 / 60 }
        let order = { (x: Top, y: Top) in (x.plays, x.seconds, y.id) > (y.plays, y.seconds, x.id) }
        songs = bySong.values.filter { $0.plays > 0 }.sorted(by: order); artists = byArtist.values.filter { $0.plays > 0 }.sorted(by: order)
    }

    /// Both Spotify histories as one: the short one only counts where the long one does not reach.
    static func join(_ year: [Listen], _ all: [Listen]) -> [Listen] {
        guard let first = all.map(\.at).min(), let last = all.map(\.at).max() else { return year }
        return all + year.filter { $0.at < first - 60 || $0.at > last + 60 }
    }
}
private extension Year.Top { mutating func add(_ l: Listen) { seconds += l.s; if l.p { plays += 1 } } }
