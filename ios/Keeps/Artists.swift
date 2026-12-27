import Foundation

/// Finds the artists someone has several songs of, for playlist suggestions.
enum Artists {
    struct Group: Identifiable, Hashable { var id: String; var name: String; var songs: [String] }

    private static func plain(_ s: String) -> String {
        s.replacingOccurrences(of: #"(\s+-\s+topic|\s*vevo)$"#, with: "", options: [.regularExpression, .caseInsensitive]).trimmingCharacters(in: .whitespaces)
    }
    static func key(_ s: String) -> String { plain(s).folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil) }
    private static func parts(_ s: String) -> [String] {
        let one = plain(s).replacingOccurrences(of: #"\s*,\s*|\s+(&|x|feat\.?|ft\.?)\s+"#, with: "\u{1}", options: [.regularExpression, .caseInsensitive])
        return one.split(separator: "\u{1}").map { plain(String($0)) }.filter { !$0.isEmpty }
    }

    /// Whether a song by `artist` belongs to the one with this key, alone or together with others.
    static func matches(_ artist: String, _ k: String) -> Bool { key(artist) == k || parts(artist).contains { key($0) == k } }

    static func first(_ artist: String) -> String { plain(artist.components(separatedBy: ", ")[0]) }

    /// Everyone, by name. A song by several counts for the first of them.
    static func everyone(_ songs: [(id: String, artist: String)]) -> [Group] {
        var found: [String: Group] = [:]
        for s in songs {
            let name = first(s.artist)
            if !name.isEmpty { found[key(name), default: Group(id: key(name), name: name, songs: [])].songs.append(s.id) }
        }
        return found.values.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    /// Artists with at least two songs, most songs first. "Marlo & the Quiet" stays one name, because neither half ever appears without the other.
    static func groups(_ songs: [(id: String, artist: String)]) -> [Group] {
        var found: [String: Group] = [:], whole: [String: [String]] = [:]
        for s in songs where !plain(s.artist).isEmpty {
            let split = parts(s.artist)
            whole[key(s.artist)] = split.map(key)
            var seen = Set<String>()
            for n in [plain(s.artist)] + split where seen.insert(key(n)).inserted { found[key(n), default: Group(id: key(n), name: n, songs: [])].songs.append(s.id) }
        }
        return found.values.filter { g in
            guard g.songs.count > 1 else { return false }
            // Two artists together are not suggested when one of them is also there alone.
            if let p = whole[g.id] { return p.count < 2 || !p.contains { whole[$0] != nil } }
            // Half of a name only counts when it was seen with different partners.
            return !whole.contains { k, p in p.count > 1 && p.contains(g.id) && Set(found[k]?.songs ?? []).isSuperset(of: g.songs) }
        }.sorted { ($1.songs.count, $0.name) < ($0.songs.count, $1.name) }
    }
}
