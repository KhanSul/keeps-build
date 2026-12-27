import Foundation

struct Track: Codable, Identifiable, Hashable {
    var id: String
    var title: String
    var artist: String
    var duration: Double
    var size: Int
    /// Where the song came from. The audio can be deleted at any time and fetched again from here.
    var videoId: String?
    var added: Double
    var art: String?
    var link: String { "https://www.youtube.com/watch?v=\(videoId ?? "")" }
    var item: Item { Item(videoId: videoId, title: title, artist: artist, duration: duration, art: art) }
}

struct Item: Codable, Hashable, Identifiable {
    var videoId: String?
    var query: String?
    var title: String
    var artist: String
    var duration: Double?
    var art: String?
    var id: String { videoId ?? query ?? title + artist }
}

struct Album: Codable, Hashable, Identifiable {
    /// The YouTube playlist that holds its songs.
    var list: String
    var title: String
    var artist: String
    var year: String?
    var art: String?
    var id: String { list }
}

struct Artist: Codable, Hashable, Identifiable {
    var id: String
    var name: String
    var art: String?
}

struct DiscoverSection: Codable, Hashable, Identifiable {
    var title: String
    var seed: String
    var items: [Item]
    var id: String { seed }
}

struct Playlist: Codable, Identifiable, Hashable {
    var id = UUID()
    var name: String
    var songs: [String]
    var art: Art?
    /// The YouTube playlist it came from, so saving that one again only adds what is new.
    var source: String?
    /// Set for an artist's playlist: later songs by the same artist join by themselves.
    var artist: String?
    var isAlbum: Bool { source.map { $0.hasPrefix("OLAK5uy_") || $0.hasPrefix("spotify:album/") } ?? false }
}

/// One song or list that was saved, and the songs it brought. Songs that were already here are not in it.
struct Past: Codable, Identifiable, Hashable {
    var id = UUID()
    var title: String
    var songs: [String]
    var list: Bool
    var added: Double
    var playlist: UUID?
}

/// One thing the person asked to save. It stays here, across launches, until the song is on the phone.
struct Adding: Codable, Identifiable, Hashable {
    var id = UUID()
    var videoId: String?
    var query: String?
    var title: String?
    var artist: String?
    /// Set once the song's name is known and it is in the library.
    var trackId: String?
    var problem: String?
    /// A whole YouTube playlist, or "spotify:" or "soundcloud:" and what its link points to, and the playlist made from it once its songs are known.
    var list: String?
    var playlist: UUID?
    /// Songs of a Spotify list that YouTube does not have.
    var missing: [String]?
    /// Spotify showed as many songs as it ever does, so the list may be longer.
    var cut: Bool?
    /// For a list moved from a Spotify file: the song to go on with, of how many. The songs wait in a file with this id.
    var next: Int?
    var of: Int?
    /// Set for what is moved from a file. True when only the names come now and the songs are downloaded when played.
    var later: Bool?
    /// One song, even when it came as a link from somewhere other than YouTube.
    var single: Bool { list.map { $0.hasPrefix("spotify:track/") || $0.hasPrefix("soundcloud:") } ?? true }
}

/// Everything Keeps remembers. New fields must be optional, so an older file still opens.
struct Saved: Codable {
    var tracks: [Track] = []
    var likes: [String] = []
    var playlists: [Playlist] = []
    var plays: [String: Int] = [:]
    var lastPlayed: [String: Double] = [:]
    /// Songs that should be on this iPhone but may still be arriving.
    var wanted: Set<String> = []
    var adding: [Adding] = []
    var lastCopied: String?
    /// Newest first.
    var history: [Past]?
    /// Songs played without being saved, from the weekly mix, Discover or a radio.
    var guests: [Track]?
    /// What the person says they like, asked once and changed in Profile.
    var genres: [String]?
    var artists: [Artist]?
    var asked: Bool?

    /// Before version 2.3 there was no history, so it starts from what the library shows: each saved list, then every other song.
    mutating func startHistory() {
        guard history == nil else { return }
        let when = Dictionary(tracks.map { ($0.id, $0.added) }, uniquingKeysWith: { a, _ in a })
        var past: [Past] = [], used = Set<String>()
        for p in playlists where p.source != nil {
            let songs = p.songs.filter { when[$0] != nil && !used.contains($0) }
            used.formUnion(songs)
            if !songs.isEmpty { past.append(Past(title: p.name, songs: songs, list: true, added: songs.compactMap { when[$0] }.max() ?? 0, playlist: p.id)) }
        }
        for t in tracks where !used.contains(t.id) { past.append(Past(title: t.title, songs: [t.id], list: false, added: t.added)) }
        history = past.sorted { $0.added > $1.added }
    }
}

enum YouTube {
    /// The playlist in a YouTube link. YouTube's own endless mixes don't count: a link from one means the song.
    static func list(in text: String) -> String? {
        guard let r = text.range(of: #"youtu(\.be|be\.com)/[^\s#]*[?&]list=[A-Za-z0-9_-]{2,}"#, options: [.regularExpression, .caseInsensitive]),
              let id = text[r].components(separatedBy: "list=").last, !id.hasPrefix("RD") || id.hasPrefix("RDCLAK") else { return nil }
        return id
    }

    /// The 11-character video id in any common YouTube link, or nil.
    static func id(in text: String) -> String? {
        let pattern = #"(?:youtu\.be/|youtube(?:-nocookie)?\.com/(?:watch\?(?:[^\s#]*&)?v=|shorts/|live/|embed/|v/))([A-Za-z0-9_-]{11})(?![A-Za-z0-9_-])"#
        guard let re = try? NSRegularExpression(pattern: pattern, options: .caseInsensitive),
              let m = re.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)),
              let r = Range(m.range(at: 1), in: text) else { return nil }
        return String(text[r])
    }
}

extension Double {
    var clock: String {
        guard isFinite, self >= 0 else { return "0:00" }
        let s = Int(self), h = s / 3600, m = s % 3600 / 60
        return h > 0 ? String(format: "%d:%02d:%02d", h, m, s % 60) : String(format: "%d:%02d", m, s % 60)
    }
}

extension Int {
    var fileSize: String { ByteCountFormatter.string(fromByteCount: Int64(self), countStyle: .file) }
    var songs: String { self == 1 ? "1 song" : "\(self) songs" }
}
