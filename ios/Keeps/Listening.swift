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
            guard title.hasSuffix(".json") || title.hasSuffix(".csv"), from + packed <= b.count else { continue }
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
    /// What was played on YouTube, from Google Takeout.
    var tube: [Listen] = []
    var empty: Bool { lists.isEmpty && liked.isEmpty && albums.isEmpty && year.isEmpty && all.isEmpty && tube.isEmpty }

    static func song(_ t: Any?, _ a: Any?) -> Item? {
        guard let t = t as? String, let a = a as? String, !t.isEmpty, !a.isEmpty else { return nil }
        return Item(query: "\(a) \(t)", title: t, artist: a)
    }

    mutating func read(_ d: Data) {
        guard let o = try? JSONSerialization.jsonObject(with: d) else { return }
        if let o = o as? [String: Any] {
            for p in o["playlists"] as? [[String: Any]] ?? [] {
                let songs = (p["items"] as? [[String: Any]] ?? []).compactMap { $0["track"] as? [String: Any] }.compactMap { Self.song($0["trackName"], $0["artistName"]) }
                add(p["name"] as? String ?? "Playlist", songs)
            }
            if o["playlists"] == nil {
                liked += (o["tracks"] as? [[String: Any]] ?? []).compactMap { Self.song($0["track"], $0["artist"]) }
                albums += (o["albums"] as? [[String: Any]] ?? []).compactMap { Self.song($0["album"], $0["artist"]) }
            }
        } else if let o = o as? [[String: Any]] {
            if o.contains(where: { $0["titleUrl"] != nil && $0["time"] != nil }) { return watched(o) }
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

    private mutating func add(_ plain: String, _ songs: [Item]) {
        var name = plain, n = 2
        while lists.contains(where: { $0.name == name }) { name = "\(plain) \(n)"; n += 1 }
        if !songs.isEmpty { lists.append(List(name: name, songs: songs)) }
    }

    /// One chosen file. Tables and text are told by their ending, everything else by what is inside.
    mutating func read(_ d: Data, name: String) {
        let file = URL(fileURLWithPath: name), kind = file.pathExtension.lowercased()
        guard ["csv", "tsv", "txt"].contains(kind) else { return read(d) }
        // shortcut: UTF-8 and UTF-16 only. Tables saved in an old national encoding lose their letters.
        let wide = d.starts(with: [0xFF, 0xFE]) || d.starts(with: [0xFE, 0xFF])
        let text = ((wide ? String(data: d, encoding: .utf16) : nil) ?? String(decoding: d, as: UTF8.self))
            .replacingOccurrences(of: "\u{FEFF}", with: "").replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n")
        add(file.deletingPathExtension().lastPathComponent, Self.songs(text, lines: kind == "txt"))
    }

    /// A playlist exporter's table, whichever of the usual column names and separators it has. With `lines`, else "Artist - Title" per line.
    private static func songs(_ text: String, lines: Bool) -> [Item] {
        let head = String(text.prefix { $0 != "\n" })
        for mark: Character in [",", ";", "\t"] {
            let names = (table(head, mark).first ?? []).map { $0.trimmingCharacters(in: .whitespaces).lowercased() }
            guard let t = ["track name", "title", "song"].compactMap({ names.firstIndex(of: $0) }).first,
                  let a = ["artist name(s)", "artist name", "artist"].compactMap({ names.firstIndex(of: $0) }).first else { continue }
            return table(text, mark).dropFirst().compactMap { row in
                guard row.count > max(t, a) else { return nil }
                let by = row[a].split { $0 == "," || $0 == ";" }.map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
                return song(row[t].trimmingCharacters(in: .whitespacesAndNewlines), by.joined(separator: ", "))
            }
        }
        if !lines { return [] }
        return text.split(separator: "\n").compactMap { line in
            let p = line.components(separatedBy: " - ")
            return p.count < 2 ? nil : song(p.dropFirst().joined(separator: " - ").trimmingCharacters(in: .whitespaces), p[0].trimmingCharacters(in: .whitespaces))
        }
    }

    /// Cells of a table. A quoted cell may hold the separator, new lines and doubled quotes.
    private static func table(_ s: String, _ mark: Character) -> [[String]] {
        var rows: [[String]] = [], row: [String] = [], cell = "", quoted = false
        var rest = s.makeIterator(), next = rest.next()
        while let c = next {
            next = rest.next()
            if quoted {
                if c != "\"" { cell.append(c) } else if next == "\"" { cell.append(c); next = rest.next() } else { quoted = false }
            } else if c == "\"", cell.isEmpty { quoted = true }
            else if c == mark { row.append(cell); cell = "" }
            else if c == "\n" { rows.append(row + [cell]); row = []; cell = "" }
            else { cell.append(c) }
        }
        if !cell.isEmpty || !row.isEmpty { rows.append(row + [cell]) }
        return rows
    }

    /// Music out of YouTube's watch history. Videos from ordinary channels cannot be told from other videos, so they are left out.
    private mutating func watched(_ o: [[String: Any]]) {
        let titles = o.compactMap { $0["titleUrl"] == nil ? nil : $0["title"] as? String }
        // Google writes "Watched" in the person's own language, before the name or after it.
        var before = "Watched ", after = ""
        if titles.count >= 20 {
            let first = Self.shared(titles, last: false), last = Self.shared(titles, last: true)
            if !first.isEmpty { before = first + " " } else if !last.isEmpty { before = ""; after = " " + last }
        }
        for e in o {
            guard e["details"] == nil, let title = e["title"] as? String, let link = e["titleUrl"] as? String, let w = e["time"] as? String, let at = Self.when(w),
                  let by = (e["subtitles"] as? [[String: Any]])?.first?["name"] as? String,
                  link.hasPrefix("https://music.youtube.com/") || e["header"] as? String == "YouTube Music" || by.hasSuffix(" - Topic") else { continue }
            var t = title
            if t.hasPrefix(before) { t = String(t.dropFirst(before.count)) }
            if t.hasSuffix(after) { t = String(t.dropLast(after.count)) }
            // shortcut: the file does not say how long anything played, so each play counts as 3 minutes.
            tube.append(Listen(at: at, s: 180, t: t, a: by.hasSuffix(" - Topic") ? String(by.dropLast(8)) : by, p: true))
        }
    }

    /// The words that at least four titles in five start with, or end with.
    private static func shared(_ titles: [String], last: Bool) -> String {
        var left = titles.map { t -> ArraySlice<Substring> in
            let w = t.split(separator: " ")
            return ArraySlice(last ? Array(w.reversed()) : w)
        }
        var found: [Substring] = []
        while let top = Dictionary(grouping: left.filter { $0.count > 1 }, by: { $0.first! }).max(by: { $0.value.count < $1.value.count }), top.value.count * 5 >= titles.count * 4 {
            found.append(top.key); left = top.value.map { $0.dropFirst() }
        }
        return (last ? Array(found.reversed()) : found).joined(separator: " ")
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
    /// The five songs played most in each month.
    var top = [[Top]](repeating: [], count: 12)
    /// Set for an example, which must never pass for someone's own listening.
    var made = false
    var minutes: Int { seconds / 60 }

    /// The first name of several, so one artist's songs with guests count for that artist.
    static func lead(_ a: String) -> String { Artists.key(a.components(separatedBy: ", ")[0]) }
    static func key(_ t: String, _ a: String) -> String { lead(a) + "|" + Artists.key(t) }

    init(_ year: Int, _ listens: [Listen], _ calendar: Calendar = .current) {
        self.year = year
        let edges = (1...13).compactMap { calendar.date(from: DateComponents(year: year, month: $0, day: 1))?.timeIntervalSince1970 }
        guard edges.count == 13 else { return }
        var byMonth = [[String: Top]](repeating: [:], count: 12)
        var bySong: [String: Top] = [:], byArtist: [String: Top] = [:], names: [String: (song: String, artist: String)] = [:]
        for l in listens where l.at >= edges[0] && l.at < edges[12] {
            seconds += l.s; if l.p { plays += 1 }
            let month = (edges.firstIndex { $0 > l.at } ?? 1) - 1
            months[month] += l.s
            // Making names comparable is slow, and most songs come many times.
            let name = names[l.t + "\u{1}" + l.a] ?? (Self.key(l.t, l.a), Self.lead(l.a)), k = name.song, who = name.artist
            names[l.t + "\u{1}" + l.a] = name
            bySong[k, default: Top(id: k, title: l.t, artist: l.a, plays: 0, seconds: 0)].add(l)
            byMonth[month][k, default: Top(id: k, title: l.t, artist: l.a, plays: 0, seconds: 0)].add(l)
            byArtist[who, default: Top(id: who, title: l.a, artist: "", plays: 0, seconds: 0)].add(l)
            // The shortest way the name was written is the artist alone. "Tyler, The Creator" stays whole.
            if let long = byArtist[who]?.title.count, l.a.count < long { byArtist[who]?.title = l.a }
        }
        months = months.map { $0 / 60 }
        let order = { (x: Top, y: Top) in (x.plays, x.seconds, y.id) > (y.plays, y.seconds, x.id) }
        songs = bySong.values.filter { $0.plays > 0 }.sorted(by: order); artists = byArtist.values.filter { $0.plays > 0 }.sorted(by: order)
        top = byMonth.map { Array($0.values.filter { $0.plays > 0 }.sorted(by: order).prefix(5)) }
    }

    /// Made-up listening to the person's own songs, to show what a year looks like before there is one. The same every time.
    static func example(_ songs: [(title: String, artist: String)], _ year: Int, _ calendar: Calendar = .current) -> Year {
        var seen = Set<String>()
        let own = songs.filter { seen.insert(key($0.title, $0.artist)).inserted }
        var listens: [Listen] = []
        for m in 0..<12 where !own.isEmpty {
            guard let start = calendar.date(from: DateComponents(year: year, month: m + 1, day: 1))?.timeIntervalSince1970 else { continue }
            // A large library gives every month its own five songs; a small one moves along by one.
            let from = m * (own.count >= 60 ? 5 : 1)
            for r in 0..<min(5, own.count) {
                let song = own[(from + r) % own.count]
                // Each place is well ahead of the next, and no two months are equally loud (7 and 12 share no divisor).
                for i in 0..<(6 + 3 * (4 - r) + m * 7 % 12) {
                    listens.append(Listen(at: start + Double(i % 27) * 86400 + 43200, s: 200, t: song.title, a: song.artist, p: true))
                }
            }
        }
        var out = Year(year, listens, calendar)
        out.made = true
        return out
    }

    /// Both Spotify histories as one: the short one only counts where the long one does not reach.
    static func join(_ year: [Listen], _ all: [Listen]) -> [Listen] {
        guard let first = all.map(\.at).min(), let last = all.map(\.at).max() else { return year }
        return all + year.filter { $0.at < first - 60 || $0.at > last + 60 }
    }
}
private extension Year.Top { mutating func add(_ l: Listen) { seconds += l.s; if l.p { plays += 1 } } }
