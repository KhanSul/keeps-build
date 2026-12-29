import SwiftUI
import Observation
import UIKit

@MainActor @Observable
final class Library {
    static let shared = Library()
    static let favorites = "favorites"

    private(set) var saved = Saved()
    private(set) var here: Set<String> = []
    private(set) var arriving: [String: Double] = [:]
    var toast: String?
    /// What the last removal took away. Offered for as long as its message shows.
    struct Undo { var tracks: [Track], here: Set<String>, likes: [String], playlists: [Playlist], history: [Past]? }
    private(set) var undo: Undo?
    /// True after a request failed for lack of a connection, until one works again.
    private(set) var offline = false

    @ObservationIgnored private var byID: [String: Track] = [:]
    @ObservationIgnored private var guest: Set<String> = []
    @ObservationIgnored private var saveTask: Task<Void, Never>?
    @ObservationIgnored private var loop: Task<Void, Never>?
    @ObservationIgnored private var adopted = false
    @ObservationIgnored private var toastTask: Task<Void, Never>?
    @ObservationIgnored private var failures: [String: (count: Int, next: Date)] = [:]
    /// The playlist a just copied song came from, offered as a whole.
    var offered: String?
    /// How many songs of a Spotify list have been looked up.
    private(set) var finding: [UUID: (done: Int, of: Int)] = [:]
    /// Set while YouTube wants fewer requests.
    private(set) var resting: Date?
    @ObservationIgnored private var rests = 0
    @ObservationIgnored private var coverTask: Task<Void, Never>?
    @ObservationIgnored private var oldCoverTask: Task<Void, Never>?
    @ObservationIgnored private var clipboard = -1
    @ObservationIgnored private var working = false
    @ObservationIgnored private var again = false
    /// Why the last song asked for could not be fetched.
    @ObservationIgnored private(set) var lastProblem = ""
    @ObservationIgnored private var urgent: [String: Task<Bool, Never>] = [:]

    var tracks: [Track] { saved.tracks }
    var playlists: [Playlist] { saved.playlists }
    var limitGB: Int { UserDefaults.standard.integer(forKey: "limitGB") }

    private init() {
        if let d = try? Data(contentsOf: Files.state) {
            if let s = try? JSONDecoder().decode(Saved.self, from: d) { saved = s; Files.dropPhotos(except: Set(s.playlists.compactMap { $0.art?.photo })) } else {
                // Never overwrite something we could not read.
                try? FileManager.default.moveItem(at: Files.state, to: Files.base.appending(path: "state-unreadable-\(Int(Date().timeIntervalSince1970)).json"))
            }
        }
        saved.startHistory()
        for i in saved.playlists.indices where saved.playlists[i].art == nil { saved.playlists[i].art = Art.make() }
        index()
        here = Files.present().intersection(byID.keys)
        clearFinished(all: false)
        Downloads.shared.onProgress = { [weak self] id, p in MainActor.assumeIsolated {
            // Small steps would redraw every list many times a second.
            guard let self, let old = self.arriving[id], p >= 1 || abs(p - old) > 0.03 else { return }
            self.arriving[id] = p
        } }
        Downloads.shared.onDone = { [weak self] id, problem in MainActor.assumeIsolated { self?.arrived(id, problem) } }
        Downloads.shared.wake()
    }

    // MARK: Looking things up

    func track(_ id: String) -> Track? { byID[id] }
    func isLiked(_ id: String) -> Bool { saved.likes.contains(id) }
    func isHere(_ id: String) -> Bool { here.contains(id) }
    func songs(_ ids: [String]) -> [Track] { ids.compactMap { byID[$0] } }
    /// What plays around a song picked outside a playlist: its album, else a playlist it is in, else the songs it was shown with.
    func around(_ id: String, _ shown: [Track]) -> [String] {
        let its = saved.playlists.filter { $0.songs.contains(id) }
        return ((its.first(where: \.isAlbum) ?? its.first).map { songs($0.songs) } ?? shown).map(\.id)
    }
    func playlist(_ id: UUID) -> Playlist? { saved.playlists.first { $0.id == id } }
    var countWords: String {
        let n = tracks.count, here = tracks.count { isHere($0.id) }
        return n == here ? n.songs : "\(n.songs), \(here) downloaded"
    }
    var newest: [Track] { saved.tracks.sorted { $0.added > $1.added } }
    var mostPlayed: [Track] {
        saved.tracks.filter { saved.plays[$0.id, default: 0] > 1 }
            .sorted { (saved.plays[$0.id, default: 0], $0.added) > (saved.plays[$1.id, default: 0], $1.added) }
    }
    var bytesHere: Int { saved.tracks.reduce(0) { $0 + (here.contains($1.id) ? $1.size : 0) } }

    private func index() {
        byID = Dictionary((saved.tracks + (saved.guests ?? [])).map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        guest = Set((saved.guests ?? []).map(\.id)).subtracting(saved.tracks.map(\.id))
    }

    // MARK: Songs that are only visiting

    /// Playable, but not in the library.
    func isGuest(_ id: String) -> Bool { guest.contains(id) }
    private func owned(_ id: String) -> Bool { byID[id] != nil && !guest.contains(id) }

    /// Makes songs playable without saving them, and gives their names back in the same order.
    /// The visitors of the time before leave. The ones really listened to stay in Recently played, without their audio.
    func visit(_ items: [Item]) -> [String] {
        var ids: [String] = [], new: [Track] = [], used = Set<String>()
        for i in items {
            guard let v = i.videoId, used.insert(v).inserted else { continue }
            ids.append("yt_" + v)
            if byID["yt_" + v] == nil { new.append(Track(id: "yt_" + v, title: i.title, artist: i.artist, duration: i.duration ?? 0, size: 0, videoId: v, added: 0, art: i.art)) }
        }
        let stay = Set(ids + Player.shared.queue), heard = Set(recent.map(\.id))
        for id in guest where !stay.contains(id) {
            Downloads.shared.cancel(id); Downloads.shared.dropPieces(id); arriving[id] = nil
            try? FileManager.default.removeItem(at: Files.audio(id)); here.remove(id)
            if !heard.contains(id) { try? FileManager.default.removeItem(at: Files.cover(id)); triedCovers.remove(id); saved.lastPlayed[id] = nil; saved.plays[id] = nil }
        }
        saved.guests = (saved.guests ?? []).filter { guest.contains($0.id) && (stay.contains($0.id) || heard.contains($0.id)) } + new
        index(); changed(); Task { await self.step() }
        return ids
    }

    /// Similar songs can go on for hours, so the files of the ones already played go. The songs stay listed.
    func emptyVisitors(but near: Set<String>) {
        for id in guest where here.contains(id) && !near.contains(id) { try? FileManager.default.removeItem(at: Files.audio(id)); here.remove(id) }
    }

    /// A visitor that is liked, or put in a playlist, moves in.
    func keep(_ id: String) {
        guard guest.contains(id), var t = byID[id] else { return }
        t.added = Date().timeIntervalSince1970; insert(t)
        remember(Past(title: t.title, songs: [id], list: false, added: t.added))
        if !here.contains(id) { saved.wanted.insert(id) }
        changed(); Task { await self.step() }
    }

    /// What was listened to last, newest first.
    var recent: [Track] { Array(saved.lastPlayed.sorted { ($0.value, $0.key) > ($1.value, $1.key) }.lazy.compactMap { self.byID[$0.key] }.prefix(30)) }
    func heard(_ id: String) { saved.lastPlayed[id] = Date().timeIntervalSince1970; changed() }
    func hideRecent(_ id: String) { saved.lastPlayed[id] = nil; changed() }

    // MARK: Tastes

    /// An empty library or not, the question comes once.
    var asks: Bool { saved.asked != true }
    func taste(genres: [String], artists: [Artist]) { saved.genres = genres; saved.artists = artists; saved.asked = true; changed() }

    // MARK: Favorites and playlists

    func toggleLike(_ id: String) {
        if let i = saved.likes.firstIndex(of: id) { let u = before([]); saved.likes.remove(at: i); say("Removed from Favorites", undo: u) }
        else { keep(id); saved.likes.insert(id, at: 0); say("Added to Favorites") }
        changed()
    }

    func toggle(_ song: String, in list: UUID) {
        guard let i = saved.playlists.firstIndex(where: { $0.id == list }) else { return }
        let name = saved.playlists[i].name
        // Asked first: keeping a visitor may already put it in its artist's playlist.
        let had = saved.playlists[i].songs.contains(song)
        keep(song)
        if had, let k = saved.playlists[i].songs.firstIndex(of: song) { let u = before([]); saved.playlists[i].songs.remove(at: k); say("Removed from \(name)", undo: u) }
        else { if !saved.playlists[i].songs.contains(song) { saved.playlists[i].songs.append(song) }; say("Added to \(name)") }
        changed()
    }

    func newPlaylist(_ name: String, with songs: [String], artist: String? = nil) {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { return }
        songs.forEach(keep)
        saved.playlists.insert(Playlist(name: name, songs: songs, art: Art.make(), artist: artist), at: 0)
        say("Created \(name)")
        changed()
    }

    /// Artists with several songs here and no playlist of their own yet.
    var suggestedArtists: [Artists.Group] {
        let have = Set(saved.playlists.compactMap(\.artist))
        return Artists.groups(newest.map { ($0.id, $0.artist) }).filter { !have.contains($0.id) }
    }

    /// Puts a new song into the library, and into its artist's playlist if there is one.
    private func insert(_ t: Track) {
        var t = t
        if guest.remove(t.id) != nil { saved.guests?.removeAll { $0.id == t.id }; if here.contains(t.id) { t.size = Files.size(Files.audio(t.id)) } }
        saved.tracks.append(t); byID[t.id] = t
        for i in saved.playlists.indices { if let a = saved.playlists[i].artist, !saved.playlists[i].songs.contains(t.id), Artists.matches(t.artist, a) { saved.playlists[i].songs.append(t.id) } }
    }

    /// Everything needed to rebuild the library, as plain text.
    func backup() -> URL? {
        func lines(_ ids: [String]) -> String { songs(ids).map { "\($0.artist) - \($0.title)\n\($0.link)" }.joined(separator: "\n") }
        let day = Date().formatted(.iso8601.year().month().day())
        var parts = ["KEEPS BACKUP \(day)\n\(saved.tracks.count.songs), \(saved.playlists.count) playlists"]
        parts.append("=== FAVORITES (\(saved.likes.count)) ===\n" + lines(saved.likes))
        for p in saved.playlists {
            let more = [p.source.map { $0.hasPrefix("spotify:") ? "From https://open.spotify.com/\($0.dropFirst(8))" : "From https://www.youtube.com/playlist?list=\($0)" }, p.artist.map { "Artist playlist: \($0)" }].compactMap { $0 }
            parts.append((["=== PLAYLIST: \(p.name) (\(p.songs.count)) ==="] + more + [lines(p.songs)]).joined(separator: "\n"))
        }
        parts.append("=== ALL SONGS, NEWEST FIRST (\(saved.tracks.count)) ===\n" + lines(newest.map(\.id)))
        let u = FileManager.default.temporaryDirectory.appending(path: "Keeps backup \(day).txt")
        do { try parts.joined(separator: "\n\n").write(to: u, atomically: true, encoding: .utf8); return u } catch { return nil }
    }

    func rename(song id: String, _ title: String, _ artist: String) {
        let title = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty, let i = saved.tracks.firstIndex(where: { $0.id == id }) else { return }
        saved.tracks[i].title = title; saved.tracks[i].artist = artist.trimmingCharacters(in: .whitespacesAndNewlines); byID[id] = saved.tracks[i]; changed()
    }

    func rename(_ id: UUID, to name: String) {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, let i = saved.playlists.firstIndex(where: { $0.id == id }) else { return }
        saved.playlists[i].name = name; changed()
    }

    func setArt(_ id: UUID, _ art: Art) {
        guard let i = saved.playlists.firstIndex(where: { $0.id == id }) else { return }
        saved.playlists[i].art = art; changed()
    }

    func deletePlaylist(_ id: UUID) {
        // What was still coming into it stops, or it would be made again.
        for a in saved.adding where a.playlist == id { cancel(a.id) }
        saved.playlists.removeAll { $0.id == id }; changed()
    }

    func played(_ id: String) {
        saved.plays[id, default: 0] += 1; heard(id)
    }

    // MARK: Downloaded or not

    func bring(_ ids: [String]) {
        for id in ids where !here.contains(id) && byID[id]?.videoId != nil { saved.wanted.insert(id); failures[id] = nil }
        changed(); Task { await self.step() }
    }

    /// Frees space. The song stays in the library with its YouTube link, so it can be downloaded again.
    func offload(_ ids: [String]) {
        var kept = 0
        for id in ids {
            guard let t = byID[id] else { continue }
            saved.wanted.remove(id)
            if arriving[id] != nil { Downloads.shared.cancel(id); arriving[id] = nil }
            Downloads.shared.dropPieces(id)
            if id == Player.shared.current { if Player.shared.playing { kept += 1; continue } else { Player.shared.letGo() } }
            try? FileManager.default.removeItem(at: Files.audio(t))
            here.remove(id)
        }
        say(kept > 0 && ids.count == 1 ? "This song is playing, so it stays for now" : ids.count == 1 ? "Download removed. The song stays in your library" : "Downloads removed. The songs stay in your library")
        changed()
    }

    /// Fetches one song right now, for playing. Fails quickly without a connection, so the player can skip on.
    /// It uses an ordinary connection: iOS may hold background downloads back for as long as it likes.
    func ensureHere(_ id: String) async -> Bool {
        if here.contains(id) { return true }
        if let t = urgent[id] { return await t.value }
        guard let v = byID[id]?.videoId else { lastProblem = "This song has no YouTube link."; return false }
        let task = Task { () -> Bool in
            Downloads.shared.cancel(id)
            if arriving[id] == nil { arriving[id] = 0 }
            do {
                // A link can stop working halfway, so one new link is worth a try.
                for last in [false, true] {
                    do { try await Downloads.shared.now(id, YouTubeClient.shared.stream(v)); break }
                    catch let t as Trouble { if t.final || t.offline || last { throw t } }
                }
                guard byID[id] != nil else { arriving[id] = nil; return false }
                arrived(id, nil)
                return true
            } catch {
                arriving[id] = nil
                offline = (error as? Trouble)?.offline == true
                lastProblem = error.localizedDescription
                return false
            }
        }
        urgent[id] = task
        let ok = await task.value
        urgent[id] = nil
        return ok
    }

    private func arrived(_ id: String, _ problem: Trouble?) {
        arriving[id] = nil
        let i = saved.adding.firstIndex { $0.trackId == id }
        if let problem {
            offline = problem.offline
            // Being offline is nobody's fault: wait, and carry on when the connection is back.
            let n = (failures[id]?.count ?? 0) + (problem.offline ? 0 : 1)
            failures[id] = (n, Date().addingTimeInterval(problem.offline ? 8 : min(300, 3 * pow(2, Double(n)))))
            if problem.busy { rest() }
            if problem.final || n >= (problem.busy ? 12 : 5) {
                saved.wanted.remove(id); failures[id] = nil
                if let i { saved.adding[i].problem = problem.text }
                say("\(byID[id]?.title ?? "A song") could not be downloaded. \(problem.text)")
                // A new song that can never be fetched should not stay behind as an empty entry.
                if problem.final, let i, byID[id]?.size == 0, !isLiked(id), !saved.playlists.contains(where: { $0.songs.contains(id) }) { saved.adding[i].trackId = nil; forget([id]) }
            }
            changed()
        } else {
            offline = false; rests = 0
            here.insert(id); saved.wanted.remove(id); failures[id] = nil
            if let k = saved.tracks.firstIndex(where: { $0.id == id }) { saved.tracks[k].size = Files.size(Files.audio(id)); byID[id] = saved.tracks[k] }
            if i != nil { say("Saved \(byID[id]?.title ?? "your song")") }
            changed(); makeRoom(keeping: id)
        }
        // Without a connection the regular round tries again; starting one here would run through every waiting song at once.
        if problem?.offline != true { Task { await self.step() } }
    }

    /// Everything waits a little, longer each time, instead of every song using up its own tries.
    private func rest() {
        guard (resting ?? .distantPast) <= Date() else { return }
        rests += 1; resting = Date().addingTimeInterval(min(300, 20 * pow(2, Double(rests - 1))))
    }

    /// Keeps the space limit by dropping the songs not played for longest. Favorites are never dropped.
    func makeRoom(keeping id: String? = nil) {
        guard limitGB > 0 else { return }
        var used = bytesHere
        let old = saved.tracks.filter { here.contains($0.id) && $0.id != id && $0.id != Player.shared.current && !isLiked($0.id) }
            .sorted { (saved.lastPlayed[$0.id] ?? $0.added) < (saved.lastPlayed[$1.id] ?? $1.added) }
        for t in old {
            if used <= limitGB * 1_000_000_000 { break }
            try? FileManager.default.removeItem(at: Files.audio(t))
            here.remove(t.id); used -= t.size
        }
    }

    /// Deletes songs, and the playlist they came as once nothing is left in it.
    func delete(_ ids: [String], with list: UUID? = nil) {
        let u = before(ids), gone = Set(ids)
        saved.adding.removeAll { $0.trackId.map { gone.contains($0) } ?? false }
        for id in ids { Player.shared.forget(id) }
        forget(ids)
        if let list, playlist(list)?.songs.isEmpty == true { saved.playlists.removeAll { $0.id == list }; saved.adding.removeAll { $0.playlist == list } }
        say(ids.count == 1 ? "Deleted \(u.tracks.first?.title ?? "")" : "Deleted \(ids.count.songs)", undo: u); changed()
    }

    private func before(_ ids: [String]) -> Undo {
        Undo(tracks: songs(ids), here: here.union(saved.wanted).intersection(ids), likes: saved.likes, playlists: saved.playlists, history: saved.history)
    }

    /// shortcut: the audio is fetched again, so without internet the songs come back with the cloud sign. Keep the files until the message is gone if that matters.
    func putBack() {
        guard let u = undo else { return }
        for t in u.tracks where !owned(t.id) { saved.tracks.append(t) }
        // What an import added in the meantime stays.
        let likes = Set(u.likes), lists = Set(u.playlists.map(\.id)), past = Set((u.history ?? []).map(\.id)), now = saved
        saved.likes = now.likes.filter { !likes.contains($0) } + u.likes
        let gone = Set(u.tracks.map(\.id))
        saved.playlists = now.playlists.filter { !lists.contains($0.id) } + u.playlists.compactMap { old in
            // Its name and cover may be new. A list that is gone comes back only when it went with these songs.
            guard var p = now.playlists.first(where: { $0.id == old.id }) else { return !old.songs.isEmpty && gone.isSuperset(of: old.songs) ? old : nil }
            let have = Set(old.songs)
            p.songs = old.songs + p.songs.filter { !have.contains($0) }
            return p
        }
        saved.history = (now.history ?? []).filter { !past.contains($0.id) } + (u.history ?? []).map { old in
            var p = old; let have = Set(old.songs)
            p.songs += now.history?.first { $0.id == old.id }?.songs.filter { !have.contains($0) } ?? []
            return p
        }
        index(); say("Put back"); bring(Array(u.here))
    }

    private func remember(_ p: Past) { saved.history = [p] + (saved.history ?? []) }
    /// What one thing that was added brought, or nil when it brought nothing new or all of it is gone.
    func past(_ id: UUID) -> Past? { saved.history?.first { $0.id == id } }

    private func forget(_ ids: [String]) {
        for id in ids {
            Downloads.shared.cancel(id); Downloads.shared.dropPieces(id)
            try? FileManager.default.removeItem(at: Files.audio(id))
            try? FileManager.default.removeItem(at: Files.cover(id))
            here.remove(id); saved.wanted.remove(id); arriving[id] = nil; triedCovers.remove(id)
            Videos.shared.delete(id)
        }
        // The lists are gone through once, however many songs go.
        let gone = Set(ids)
        saved.tracks.removeAll { gone.contains($0.id) }; saved.guests?.removeAll { gone.contains($0.id) }; saved.likes.removeAll { gone.contains($0) }
        for i in saved.playlists.indices { saved.playlists[i].songs.removeAll { gone.contains($0) } }
        let past = (saved.history ?? []).map { p in var p = p; p.songs.removeAll { gone.contains($0) }; return p }
        saved.history = past.filter { !$0.songs.isEmpty }
        index()
    }

    // MARK: Adding songs

    /// Takes any text holding a YouTube, Spotify or SoundCloud link. Returns false when there is none.
    @discardableResult
    func add(link: String) -> Bool {
        let songs = Spotify.tracks(in: link)
        if songs.count > 1 {
            let day = "Spotify songs " + Date.now.formatted(.dateTime.day().month(.wide))
            var name = day, n = 2
            while saved.adding.contains(where: { $0.list == "file:" + name }) || saved.playlists.contains(where: { $0.source == "file:" + name }) { name = "\(day) (\(n))"; n += 1 }
            move(name, songs.map { Item(query: "spotify:" + $0, title: "", artist: "") })
            return true
        }
        if let s = Spotify.link(in: link) { add(list: "spotify:" + s); return true }
        if let s = SoundCloud.link(in: link) { add(list: "soundcloud:" + s); return true }
        let list = YouTube.list(in: link)
        if let v = YouTube.id(in: link) { add(videoId: v); offered = list; return true }
        guard let list else { return false }
        add(list: list); return true
    }

    /// Saves a whole YouTube playlist or album as a playlist. Doing it again adds the songs that are new in it.
    func add(list: String, title: String? = nil) {
        offered = nil
        if let i = saved.adding.firstIndex(where: { $0.list == list }) {
            if !finished(saved.adding[i]) { retry(saved.adding[i].id); return }
            saved.adding.remove(at: i)
        }
        push(Adding(title: title, list: list))
    }

    static let liked = "liked:"
    /// Moves songs known only by name, as many as there are. They are looked up on YouTube bit by bit, and Keeps goes on where it was after a restart.
    func move(_ name: String, _ songs: [Item], favorites: Bool = false, later: Bool = false) {
        let l = favorites ? Self.liked : "file:" + name
        guard !songs.isEmpty, !saved.adding.contains(where: { $0.list == l && $0.next != nil && $0.problem == nil }) else { return }
        let a = Adding(title: name, list: l, next: 0, of: songs.count, later: later)
        guard let d = try? JSONEncoder().encode(songs), (try? d.write(to: Files.move(a.id), options: .atomic)) != nil else { say("There is no space left on this iPhone"); return }
        for old in saved.adding where old.list == l { try? FileManager.default.removeItem(at: Files.move(old.id)) }
        saved.adding.removeAll { $0.list == l }
        push(a)
    }
    /// An album known by name. YouTube Music is asked which one it is first.
    func move(album: Item, later: Bool = false) {
        let l = "album:\(album.artist)\u{1}\(album.title)"
        if !saved.adding.contains(where: { $0.list == l }) { push(Adding(title: album.title, list: l, later: later)) }
    }
    /// Whether names from Spotify are still being looked up. That needs Keeps open.
    var moving: Bool { saved.adding.contains { $0.next != nil && $0.problem == nil } }

    func add(videoId v: String, title: String? = nil, artist: String? = nil) {
        if guest.contains("yt_" + v) { keep("yt_" + v); say("Saved to your library"); return }
        if byID["yt_" + v] != nil {
            say("Already in your library")
            if !here.contains("yt_" + v) { bring(["yt_" + v]) }
            return
        }
        if let i = saved.adding.firstIndex(where: { $0.videoId == v }) { retry(saved.adding[i].id); return }
        push(Adding(videoId: v, title: title, artist: artist))
    }

    func add(_ item: Item) {
        if let v = item.videoId { add(videoId: v, title: item.title, artist: item.artist) }
        else if let q = item.query, !saved.adding.contains(where: { $0.query == q }) { push(Adding(query: q, title: item.title, artist: item.artist)) }
    }

    private func push(_ a: Adding) { saved.adding.insert(a, at: 0); changed(); Task { await self.step() } }

    func retry(_ id: UUID) {
        guard let i = saved.adding.firstIndex(where: { $0.id == id }), saved.adding[i].problem != nil else { return }
        saved.adding[i].problem = nil
        if saved.adding[i].next != nil { changed(); Task { await self.step() } }
        else if saved.adding[i].list == Self.liked { bring(saved.likes) }
        else if let t = saved.adding[i].trackId { bring([t]) } else if let p = saved.adding[i].playlist { bring(playlist(p)?.songs ?? []) } else { changed(); Task { await self.step() } }
    }

    func cancel(_ id: UUID) {
        guard let a = saved.adding.first(where: { $0.id == id }) else { return }
        saved.adding.removeAll { $0.id == id }
        if let t = a.trackId, !here.contains(t) { forget([t]) }
        // Stops the rest of a playlist. Its songs stay listed and can be downloaded from the playlist later.
        if a.next != nil { try? FileManager.default.removeItem(at: Files.move(id)) }
        for t in (a.list == Self.liked ? past(id)?.songs : brought(a)) ?? [] where !here.contains(t) { saved.wanted.remove(t); Downloads.shared.cancel(t); arriving[t] = nil }
        changed()
    }

    func finished(_ a: Adding) -> Bool {
        if a.list != nil { return a.next == nil && brought(a) != nil && left(a) == 0 }
        return a.trackId.map { here.contains($0) } ?? false
    }
    /// The songs of a list, once some are known. Liked songs from Spotify are in Favorites, not in a playlist.
    func brought(_ a: Adding) -> [String]? { a.list == Self.liked ? (a.next == 0 ? nil : past(a.id)?.songs ?? []) : a.playlist.flatMap { playlist($0)?.songs } }
    /// Songs of a list still on their way.
    func left(_ a: Adding) -> Int { (brought(a) ?? []).filter { saved.wanted.contains($0) }.count }
    /// At a launch, lists with songs YouTube does not have stay, so their names can still be read.
    func clearFinished(all: Bool = true) {
        // Decided first, removed second: reading `saved` while changing it stops the app.
        let done = Set(saved.adding.filter { finished($0) && (all || $0.missing == nil) }.map(\.id))
        saved.adding.removeAll { done.contains($0.id) }; changed()
    }

    func status(of item: Item) -> Adding? { saved.adding.first { item.videoId != nil ? $0.videoId == item.videoId : $0.query == item.query } }
    func owns(_ item: Item) -> Bool { item.videoId.map { owned("yt_" + $0) } ?? status(of: item).map(finished) ?? false }

    func has(_ a: Album) -> Bool { saved.playlists.contains { $0.source == a.list } }

    /// The artists listened to most. Favorites count most, then what gets played.
    var topArtists: [String] {
        var score: [String: (name: String, points: Int)] = [:]
        for a in saved.artists ?? [] { score[Artists.key(a.name)] = (a.name, 12) }
        for t in saved.tracks where !t.artist.isEmpty {
            score[Artists.key(t.artist), default: (t.artist, 0)].points += (isLiked(t.id) ? 4 : 1) + min(5, saved.plays[t.id, default: 0])
        }
        return score.values.sorted { ($0.points, $1.name) > ($1.points, $0.name) }.map { $0.name }
    }

    func copyLink(_ t: Track) {
        UIPasteboard.general.string = t.link
        saved.lastCopied = t.videoId   // so Add does not take it for a new one
        say("Link copied"); changed()
    }

    /// The copied YouTube, Spotify or SoundCloud link, once. iOS asks before the first read unless the person allows it in Settings.
    func copiedLink() async -> String? {
        let board = UIPasteboard.general
        // Unchanged since the last look, so there is nothing to ask iOS for.
        guard board.changeCount != clipboard, board.hasStrings || board.hasURLs else { return nil }
        let looksLikeLink: Bool = await withCheckedContinuation { c in
            board.detectPatterns(for: [.probableWebURL]) { r in c.resume(returning: ((try? r.get())?.isEmpty == false)) }
        }
        guard looksLikeLink || board.hasURLs else { return nil }
        let text = board.string ?? board.url?.absoluteString
        UserDefaults.standard.set(true, forKey: "askedToPaste")
        guard let text else { return nil }
        clipboard = board.changeCount
        let songs = Spotify.tracks(in: text), many = songs.count > 1 ? "\(songs.count) \(songs[0]) \(songs[songs.count - 1])" : nil
        guard let v = many ?? Spotify.link(in: text) ?? SoundCloud.link(in: text) ?? YouTube.id(in: text) ?? YouTube.list(in: text), saved.lastCopied != v else { return nil }
        saved.lastCopied = v; changed()
        return text
    }

    // MARK: Doing the work

    func start() {
        loop?.cancel()
        loop = Task { [weak self] in
            while !Task.isCancelled {
                await self?.step()
                try? await Task.sleep(for: .seconds(5))
            }
        }
        if oldCoverTask == nil, !UserDefaults.standard.bool(forKey: "spotifyCovers") { oldCoverTask = Task { await self.oldCovers(); self.oldCoverTask = nil } }
    }

    func stop() { loop?.cancel(); loop = nil; UIApplication.shared.isIdleTimerDisabled = false; saveNow() }

    /// One round: find out what new links are, then start downloads. Safe to call at any time.
    func step() async {
        if working { again = true; return }
        working = true
        let hold = UIApplication.shared.beginBackgroundTask()
        defer { working = false; UIApplication.shared.endBackgroundTask(hold) }
        repeat {
            again = false
            UIApplication.shared.isIdleTimerDisabled = moving && loop != nil   // the screen going dark would stop a move
            let new = saved.adding.filter { $0.next == nil && $0.trackId == nil && $0.playlist == nil && $0.problem == nil && $0.list != Self.liked }
            // One bit of one moved list per round, oldest first, so links and downloads get their turn in between.
            let now = new.prefix(3) + saved.adding.filter { $0.next != nil && $0.problem == nil }.suffix(1)
            if (resting ?? .distantPast) > Date() { break }
            await withTaskGroup(of: Void.self) { g in for a in now { g.addTask { await self.identify(a) } } }
            if new.count > 3, !offline { again = true }
            await download()
        } while again
    }

    /// Finds the title, artist and cover, and puts the song in the library.
    private func identify(_ a: Adding) async {
        do {
            var v = a.videoId
            if let l = a.list, a.single {
                let song = l.hasPrefix("soundcloud:") ? try await SoundCloud.song(String(l.dropFirst(11))) : try await Spotify.page(String(l.dropFirst(8))).songs.first
                guard let want = song, let got = try await YouTubeClient.shared.match(want) else { throw Trouble(text: "YouTube does not have this song.", final: true) }
                v = got.videoId
            } else if a.next != nil { try await carry(a); changed(); return
            } else if let l = a.list, l.hasPrefix("album:") { try await name(a, l); changed(); return
            } else if let l = a.list { try await unpack(a, l); changed(); return }
            if v == nil, let q = a.query { v = try await YouTubeClient.shared.search(q).first?.videoId }
            guard let v else { throw Trouble(text: "Nothing found on YouTube.", final: true) }
            let item = try await YouTubeClient.shared.info(v)
            offline = false
            guard let i = saved.adding.firstIndex(where: { $0.id == a.id }) else { return }
            let id = "yt_" + v
            if !owned(id) {
                insert(Track(id: id, title: item.title, artist: item.artist, duration: item.duration ?? 0, size: 0,
                             videoId: v, added: Date().timeIntervalSince1970, art: item.art))
                remember(Past(id: a.id, title: item.title, songs: [id], list: false, added: Date().timeIntervalSince1970))
                Task { await self.fetchCover(id, item) }
            }
            saved.adding[i].videoId = v; saved.adding[i].trackId = id; saved.adding[i].list = nil
            saved.adding[i].title = item.title; saved.adding[i].artist = item.artist
            if !here.contains(id) { saved.wanted.insert(id) }
        } catch let t as Trouble {
            if t.offline { offline = true; return }
            if t.busy { rest(); return }
            let n = (failures[a.id.uuidString]?.count ?? 0) + 1
            failures[a.id.uuidString] = (n, .now)
            if t.final || n >= 4 { failures[a.id.uuidString] = nil; if let i = saved.adding.firstIndex(where: { $0.id == a.id }) { saved.adding[i].problem = t.text } }
        } catch {}
        changed()
    }

    /// Turns a YouTube playlist into one here. Its list already has every name and length, so no song needs a question of its own.
    private func unpack(_ a: Adding, _ l: String) async throws {
        var lost: [String] = [], cover: String?
        let got: YouTubeClient.List
        if l.hasPrefix("spotify:") { (got, lost, cover) = try await translate(a, String(l.dropFirst(8))) } else { got = try await YouTubeClient.shared.list(l) }
        offline = false
        guard let i = saved.adding.firstIndex(where: { $0.id == a.id }) else { return }
        let now = Date().timeIntervalSince1970
        var ids: [String] = [], fresh: [String] = []
        for (n, item) in got.items.enumerated() {
            guard let v = item.videoId else { continue }
            ids.append("yt_" + v)
            // A little apart in time, so "newest first" keeps the playlist's own order.
            if !owned("yt_" + v) { fresh.append("yt_" + v); insert(Track(id: "yt_" + v, title: item.title, artist: item.artist, duration: item.duration ?? 0, size: 0, videoId: v, added: now - Double(n) / 1000, art: item.art)) }
        }
        var first: Item?
        if let p = saved.playlists.firstIndex(where: { $0.source == l }) {
            let have = Set(saved.playlists[p].songs)
            saved.playlists[p].songs += ids.filter { !have.contains($0) }
            saved.adding[i].playlist = saved.playlists[p].id
        } else {
            let p = Playlist(name: got.title, songs: ids, art: Art.make(), source: l)
            saved.playlists.insert(p, at: 0); saved.adding[i].playlist = p.id
            if p.isAlbum { first = got.items.first }
        }
        if let p = saved.adding[i].playlist, cover != nil || first != nil { Task { [cover, first] in await self.listCover(p, cover, first) } }
        if !fresh.isEmpty { remember(Past(id: a.id, title: got.title, songs: fresh, list: true, added: now, playlist: saved.adding[i].playlist)) }
        saved.adding[i].title = got.title; saved.adding[i].missing = lost.isEmpty ? nil : lost
        if saved.adding[i].later != true { for id in ids where !here.contains(id) { saved.wanted.insert(id); failures[id] = nil } }
    }

    /// A list shows its cover on Spotify, an album else its real cover. Without either it keeps the drawn one.
    /// False when there was no connection for the Spotify one.
    @discardableResult private func listCover(_ id: UUID, _ link: String?, _ song: Item? = nil) async -> Bool {
        guard playlist(id)?.art?.photo == nil else { return true }
        var data: Data?, reached = true
        if let link { do { data = try await Self.picture(link) } catch { reached = false } }
        if data == nil, let song { data = await YouTubeClient.shared.cover(song) }
        let name = "photo-\(UUID().uuidString).jpg"
        // Looked up again: the list may be gone, or have a photo of the person's own by now.
        guard let d = data, let i = saved.playlists.firstIndex(where: { $0.id == id }), saved.playlists[i].art?.photo == nil,
              (try? d.write(to: Files.photo(name), options: .atomic)) != nil else { return reached }
        saved.playlists[i].art?.photo = name; saved.playlists[i].art?.icon = nil; changed()
        return reached
    }

    /// The picture at an https address, or nil when it is not one. Throws without a connection.
    private static func picture(_ link: String) async throws -> Data? {
        guard let url = URL(string: link) else { return nil }
        var safe = url.scheme == "https"
        #if DEBUG
        if ProcessInfo.processInfo.environment["KEEPS_YT"] != nil, url.scheme == "http", url.host == "localhost" { safe = true }
        #endif
        guard safe else { return nil }
        let (d, answer) = try await URLSession.shared.data(for: URLRequest(url: url, timeoutInterval: 20))
        return (answer as? HTTPURLResponse)?.statusCode == 200 && UIImage(data: d) != nil ? d : nil
    }

    /// Lists saved from Spotify before Keeps took their covers get them once.
    private func oldCovers() async {
        var done = true
        for p in saved.playlists where p.art?.photo == nil {
            guard let s = p.source, s.hasPrefix("spotify:playlist/") || s.hasPrefix("spotify:album/") else { continue }
            do {
                let page = try await Spotify.page(String(s.dropFirst(8)))
                if let c = page.cover, !(await listCover(p.id, c)) { done = false }
            } catch let t as Trouble {
                if !t.final { done = false }   // tried again another time
                if t.offline { break }
            } catch { done = false }
        }
        if done { UserDefaults.standard.set(true, forKey: "spotifyCovers") }
    }

    /// Finds every song of a Spotify list on YouTube, four at a time, keeping the order.
    private func translate(_ a: Adding, _ link: String) async throws -> (YouTubeClient.List, [String], String?) {
        let page = try await Spotify.page(link)
        var all = page.songs
        if let i = saved.adding.firstIndex(where: { $0.id == a.id }) { saved.adding[i].title = page.title; saved.adding[i].cut = all.count >= Spotify.most ? true : nil }
        defer { finding[a.id] = nil }
        let got = try await look(a, &all, from: 0, of: all.count)
        var used = Set<String>()
        let items = got.compactMap { $0 }.filter { used.insert($0.id).inserted }
        guard !items.isEmpty else { throw Trouble(text: "YouTube has none of these songs.", final: true) }
        return (YouTubeClient.List(title: page.title, items: items), Self.lost(all, got), page.cover)
    }

    private static func lost(_ all: [Item], _ got: [Item?]) -> [String] { zip(all, got).filter { $0.1 == nil }.map { "\($0.0.artist) - \($0.0.title)" } }

    /// Fills in the names of songs that came as links, so the ones not found can be told by name.
    private func look(_ a: Adding, _ all: inout [Item], from: Int, of: Int) async throws -> [Item?] {
        let asked = all
        var got = [Item?](repeating: nil, count: asked.count), names = asked, done = 0
        finding[a.id] = (from, of)
        try await withThrowingTaskGroup(of: (Int, Item, Item?, Trouble?).self) { g in
            var next = 0, bad = 0
            func more() {
                if next < asked.count {
                    let n = next; next += 1
                    g.addTask {
                        var want = Item(title: "a song it does not show", artist: "Spotify")
                        do {
                            guard let named = try await Self.named(asked[n]) else { return (n, want, nil, nil) }
                            want = named
                            return (n, want, try await YouTubeClient.shared.match(want), nil)
                        } catch let t as Trouble where !t.offline && !t.busy { return (n, want, nil, t) }
                    }
                }
            }
            for _ in 0..<4 { more() }
            while let (n, want, item, trouble) = try await g.next() {
                // One song that fails is counted as not found. When all of them do, the trouble is not with the songs.
                if let trouble { bad += 1; if bad == asked.count { throw trouble } }
                guard saved.adding.contains(where: { $0.id == a.id }) else { throw CancellationError() }
                names[n] = want; got[n] = item; done += 1; finding[a.id] = (from + done, of); more()
            }
        }
        all = names
        return got
    }

    /// A copied song link has no name yet; its own small page does. Nil when Spotify does not show the song, which must not stop the rest.
    private nonisolated static func named(_ song: Item) async throws -> Item? {
        guard song.title.isEmpty, let link = song.query.flatMap({ Spotify.link(in: $0) }) else { return song }
        do { return try await Spotify.page(link).songs.first } catch let t as Trouble where t.final { return nil }
    }

    /// The next forty songs of a list from a Spotify file.
    private func carry(_ a: Adding) async throws {
        guard let l = a.list, let from = a.next, let d = try? Data(contentsOf: Files.move(a.id)), let all = try? JSONDecoder().decode([Item].self, from: d), from < all.count else {
            throw Trouble(text: "This list is gone. Choose your Spotify file again.", final: true)
        }
        var size = 40
        #if DEBUG
        if ProcessInfo.processInfo.environment["KEEPS_YT"] != nil { size = 2 }   // so the tests need several parts
        #endif
        var part = Array(all[from..<min(from + size, all.count)])
        let got = try await look(a, &part, from: from, of: all.count), end = from + part.count
        offline = false; failures[a.id.uuidString] = nil
        guard let i = saved.adding.firstIndex(where: { $0.id == a.id }) else { return }
        let time = Date().timeIntervalSince1970, title = a.title ?? "Spotify"
        var ids: [String] = [], fresh: [String] = []
        for (n, item) in got.enumerated() {
            guard let item, let v = item.videoId, !ids.contains("yt_" + v) else { continue }
            ids.append("yt_" + v)
            if !owned("yt_" + v) { fresh.append("yt_" + v); insert(Track(id: "yt_" + v, title: item.title, artist: item.artist, duration: item.duration ?? 0, size: 0, videoId: v, added: time - Double(n) / 1000, art: item.art)) }
        }
        if l == Self.liked { let have = Set(saved.likes); saved.likes += ids.filter { !have.contains($0) } }
        else if let p = saved.playlists.firstIndex(where: { $0.source == l }) {
            let have = Set(saved.playlists[p].songs)
            saved.playlists[p].songs += ids.filter { !have.contains($0) }; saved.adding[i].playlist = saved.playlists[p].id
        } else if !ids.isEmpty {
            let p = Playlist(name: title, songs: ids, art: Art.make(), source: l)
            saved.playlists.insert(p, at: 0); saved.adding[i].playlist = p.id
        }
        if let h = saved.history?.firstIndex(where: { $0.id == a.id }) { saved.history?[h].songs += fresh }
        else if !fresh.isEmpty { remember(Past(id: a.id, title: title, songs: fresh, list: true, added: time, playlist: saved.adding[i].playlist)) }
        let lost = (saved.adding[i].missing ?? []) + Self.lost(part, got)
        saved.adding[i].missing = lost.isEmpty ? nil : lost
        if saved.adding[i].later != true { for id in ids where !here.contains(id) { saved.wanted.insert(id); failures[id] = nil } }
        if end < all.count {
            saved.adding[i].next = end
            // iOS closes an app that works on too long unseen. The rest is done when Keeps is opened again.
            if UIApplication.shared.backgroundTimeRemaining > 60 { again = true }
            return
        }
        finding[a.id] = nil
        // Nothing at all: the list is kept, so Try again can start over.
        if l != Self.liked, saved.adding[i].playlist == nil { saved.adding[i].next = 0; saved.adding[i].missing = nil; saved.adding[i].problem = "YouTube has none of these songs."; return }
        saved.adding[i].next = nil
        try? FileManager.default.removeItem(at: Files.move(a.id))
    }

    /// Finds the album on YouTube Music. The next round saves it like any album.
    private func name(_ a: Adding, _ l: String) async throws {
        let p = l.dropFirst(6).components(separatedBy: "\u{1}"), found = try await YouTubeClient.shared.everything(p.joined(separator: " ")).albums
        offline = false
        guard let hit = Spotify.best(Item(title: p[p.count - 1], artist: p[0]), found.map { Item(videoId: $0.list, title: $0.title, artist: $0.artist) })?.item.videoId else { throw Trouble(text: "YouTube Music does not have this album.", final: true) }
        guard let i = saved.adding.firstIndex(where: { $0.id == a.id }) else { return }
        if saved.playlists.contains(where: { $0.source == hit }) { saved.adding.remove(at: i) } else { saved.adding[i].list = hit; again = true }
    }

    /// Starts waiting downloads, a few at a time. Each one that ends starts the next, also in the background.
    private func download() async {
        // Downloads iOS went on with while Keeps was closed. Only asked at the start: iOS still lists one that just failed, and it would be waited for forever.
        if !adopted {
            adopted = true
            for id in await Downloads.shared.running() where arriving[id] == nil && urgent[id] == nil && failures[id] == nil && saved.wanted.contains(id) { arriving[id] = 0 }
        }
        let waiting = saved.tracks.filter {
            saved.wanted.contains($0.id) && !here.contains($0.id) && arriving[$0.id] == nil && urgent[$0.id] == nil && (failures[$0.id]?.next ?? .distantPast) <= Date()
        }.sorted { $0.added > $1.added }
        await withTaskGroup(of: Void.self) { g in
            if (resting ?? .distantPast) > Date() { return }
            // A long playlist hands iOS more songs at once, so it carries on well after Keeps goes to the background.
            let room = max(0, (waiting.count > 10 ? 20 : 5) - arriving.count)
            if !offline, min(room, waiting.count) > 5 { again = true }
            for t in waiting.prefix(min(5, room)) {
                guard let v = t.videoId else { saved.wanted.remove(t.id); continue }
                arriving[t.id] = 0
                g.addTask { await self.begin(t.id, v) }
            }
        }
        if coverTask == nil { coverTask = Task { await self.fetchCovers(); self.coverTask = nil } }
    }

    private func begin(_ id: String, _ v: String) async {
        do {
            let s = try await YouTubeClient.shared.stream(v)
            offline = false
            guard saved.wanted.contains(id), urgent[id] == nil, !here.contains(id) else { if urgent[id] == nil { arriving[id] = nil }; return }
            Downloads.shared.start(id, s)
        } catch is CancellationError { arriving[id] = nil } catch {
            guard urgent[id] == nil else { return }
            arrived(id, error as? Trouble ?? Trouble(text: "Something went wrong. Keeps tries again."))
        }
    }

    /// Missing covers, four at a time, beside the downloads.
    private func fetchCovers() async {
        let missing = (newest + (saved.guests ?? [])).filter {
            guard $0.videoId != nil, !triedCovers.contains($0.id) else { return false }
            guard FileManager.default.fileExists(atPath: Files.cover($0.id).path) else { return true }
            triedCovers.insert($0.id); return false   // here already, so the file is not looked for every round
        }
        for from in stride(from: 0, to: missing.count, by: 4) {
            if offline { return }
            await withTaskGroup(of: Void.self) { g in
                for t in missing[from..<min(from + 4, missing.count)] { g.addTask { await self.fetchCover(t.id, Item(videoId: t.videoId, title: t.title, artist: t.artist, art: t.art)) } }
            }
        }
    }

    private(set) var coverRound = 0
    @ObservationIgnored private var triedCovers = Set<String>()
    private func fetchCover(_ id: String, _ item: Item) async {
        guard !offline, triedCovers.insert(id).inserted, let d = await YouTubeClient.shared.cover(item), byID[id] != nil else { return }
        try? d.write(to: Files.cover(id), options: .atomic)
        coverRound += 1
    }

    // MARK: Saving

    func say(_ text: String, undo u: Undo? = nil) {
        toast = text; undo = u; toastTask?.cancel()
        toastTask = Task { try? await Task.sleep(for: .seconds(u == nil ? 2 : 5)); if !Task.isCancelled { self.toast = nil; self.undo = nil } }
    }

    private func changed() {
        saveTask?.cancel()
        saveTask = Task { try? await Task.sleep(for: .milliseconds(400)); if !Task.isCancelled { self.saveNow() } }
    }

    func saveNow() {
        if let d = try? JSONEncoder().encode(saved) { try? d.write(to: Files.state, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication]) }
    }
}
