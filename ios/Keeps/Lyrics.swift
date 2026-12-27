import Foundation

/// A song's words, from LRCLIB (lrclib.net): free and without a key.
struct Lyrics: Codable, Equatable, Sendable {
    struct Line: Codable, Equatable, Sendable { var time: Double; var text: String }
    /// Timed lines. One without text is a break in the singing.
    var lines: [Line] = []
    var plain: String?
    var instrumental = false
    var isNone: Bool { lines.isEmpty && plain == nil && !instrumental }

    /// How early a line lights up.
    static let lead = 0.2
    func line(at time: Double) -> Int? { lines.lastIndex { $0.time <= time + Self.lead } }

    /// LRC: "[mm:ss.xx] text", several stamps for a line sung again, "[offset:ms]" where plus means earlier.
    static func parse(_ lrc: String) -> [Line] {
        var found: [Line] = [], offset = 0.0
        for row in lrc.split(whereSeparator: \.isNewline) {
            var rest = row.trimmingCharacters(in: .whitespaces)[...], times: [Double] = []
            if rest.hasPrefix("[offset:"), rest.hasSuffix("]") { offset = (Double(rest.dropFirst(8).dropLast().trimmingCharacters(in: .whitespaces)) ?? 0) / 1000; continue }
            while let r = rest.range(of: #"^\[\d{1,3}:\d{2}([.:]\d{1,3})?\]"#, options: [.regularExpression, .anchored]) {
                let p = rest[r].dropFirst().dropLast().split { $0 == ":" || $0 == "." }.map(String.init)
                rest = rest[r.upperBound...].drop { $0 == " " }
                guard let m = Double(p[0]), let s = Double(p[1]), s < 60 else { continue }
                times.append(m * 60 + s + (p.count > 2 ? Double("0." + p[2]) ?? 0 : 0))
            }
            found += times.map { Line(time: $0, text: String(rest)) }
        }
        // Lines at the same time keep the order they were written in.
        return found.enumerated().sorted { ($0.element.time, $0.offset) < ($1.element.time, $1.offset) }.map { Line(time: max(0, $0.element.time - offset), text: $0.element.text) }
    }

    // MARK: Choosing the right record

    struct Record: Decodable, Sendable {
        var trackName: String?, artistName: String?
        var duration: Double?
        var instrumental: Bool?
        var plainLyrics: String?, syncedLyrics: String?
    }

    private static func words(_ s: String) -> Set<String> {
        Set(s.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil).split { !$0.isLetter && !$0.isNumber }.map(String.init))
    }
    /// The title without "(Official Video)", "[…", " - Remastered" and guests.
    static func clean(_ title: String) -> String {
        let s = title.replacingOccurrences(of: #"\([^)]*\)|\[[^\]]*\]|[\(\[].*$| - .*$|\s(feat|ft)\.? .*$"#, with: " ", options: [.regularExpression, .caseInsensitive]).trimmingCharacters(in: .whitespaces)
        return s.isEmpty ? title : s
    }
    private static let versions: Set<String> = ["remix", "live", "karaoke", "instrumental", "acoustic", "sped", "slowed", "nightcore"]

    /// Timed lines only from a record of the same name, first artist, version and length. Otherwise the words alone.
    static func pick(_ records: [Record], title: String, artist: String, duration: Double) -> Lyrics {
        let name = words(clean(title)), by = words(Artists.first(artist)), kind = words(title).intersection(versions)
        let same = records.filter { words(clean($0.trackName ?? "")) == name && by.isSubset(of: words($0.artistName ?? "")) }
        func off(_ r: Record) -> Double { duration > 0 ? abs((r.duration ?? -1000) - duration) : 1000 }
        let near = same.sorted { off($0) < off($1) }
        let close = near.filter { off($0) <= 3 && words($0.trackName ?? "").intersection(versions) == kind }
        for r in close {
            let lines = parse(r.syncedLyrics ?? "")
            if lines.contains(where: { !$0.text.isEmpty }) { return Lyrics(lines: lines) }
        }
        if close.contains(where: { $0.instrumental == true }) { return Lyrics(instrumental: true) }
        for r in near {
            let text = (r.plainLyrics ?? parse(r.syncedLyrics ?? "").map(\.text).joined(separator: "\n")).trimmingCharacters(in: .whitespacesAndNewlines)
            if !text.isEmpty { return Lyrics(plain: text) }
        }
        return Lyrics(instrumental: !same.isEmpty && same.allSatisfy { $0.instrumental == true })
    }

    // MARK: Asking

    /// Throws when LRCLIB could not be asked, so that only a real "no" is remembered.
    static func find(title: String, artist: String, duration: Double) async throws -> Lyrics {
        var title = title
        let first = Artists.first(artist)
        // A video's name can start with the artist.
        if !first.isEmpty, let r = title.range(of: first + " - ", options: [.caseInsensitive, .anchored]) { title = String(title[r.upperBound...]) }
        let song = [("track_name", clean(title)), ("artist_name", first)]
        var records: [Record] = []
        let seconds = duration.rounded()
        if seconds >= 1, seconds <= 3600, let d = try await ask("get", song + [("duration", String(Int(seconds)))]), let r = try? JSONDecoder().decode(Record.self, from: d) { records = [r] }
        var best = pick(records, title: title, artist: artist, duration: duration)
        // The second search is for records that name the artists or the song another way.
        for query in [song, [("q", "\(first) \(clean(title))")]] where best.lines.isEmpty && !best.instrumental {
            do {
                guard let d = try await ask("search", query) else { continue }
                records += try JSONDecoder().decode([Record].self, from: d)
                best = pick(records, title: title, artist: artist, duration: duration)
            } catch {
                // Words already in hand are worth more than an error.
                if best.isNone || error is CancellationError { throw error }
                break
            }
        }
        return best
    }

    /// The reply, or nil when LRCLIB has nothing for this question.
    private static func ask(_ path: String, _ query: [(String, String)]) async throws -> Data? {
        var base = "https://lrclib.net"
        #if DEBUG
        if let s = ProcessInfo.processInfo.environment["KEEPS_YT"] { base = s }
        #endif
        var c = URLComponents(string: "\(base)/api/\(path)")!
        c.queryItems = query.map { URLQueryItem(name: $0.0, value: $0.1) }
        c.percentEncodedQuery = c.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%2B")   // or it is read as a space
        var r = URLRequest(url: c.url!, timeoutInterval: 20)
        r.setValue("Keeps", forHTTPHeaderField: "User-Agent")
        let d: Data, code: Int
        do { let (x, a) = try await URLSession.shared.data(for: r); d = x; code = (a as? HTTPURLResponse)?.statusCode ?? 0 }
        catch let e as URLError { if e.code == .cancelled { throw CancellationError() }; throw Trouble(text: "No internet connection.", offline: true) }
        if code == 200 { return d }
        if code == 404 || code == 400 { return nil }
        throw Trouble(text: "LRCLIB did not answer. Try again in a moment.")
    }
}
