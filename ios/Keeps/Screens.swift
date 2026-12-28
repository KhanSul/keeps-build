import SwiftUI

/// A song from YouTube Music. A tap plays it at once without saving; the button beside it saves it.
struct ItemRow: View {
    @Environment(Library.self) private var library
    @Environment(Player.self) private var player
    let item: Item
    var rank: Int?
    /// The songs shown around this one. They play after it.
    var among: [Item]?
    /// In Add, a tap saves.
    var saves = false
    var played: () -> Void = {}
    var body: some View {
        let a = library.status(of: item), owned = library.owns(item), id = "yt_" + (item.videoId ?? "")
        HStack(spacing: 0) {
            Button {
                if owned || (!saves && item.videoId != nil) { player.play(library.visit(among ?? [item]), from: id); played() } else { save(a) }
            } label: {
                HStack(spacing: 13) {
                    if let rank { Text("\(rank)").font(.keeps(17, .bold)).frame(width: 26) }
                    WebCover(url: item.art).frame(width: 54, height: 54)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(item.title).font(.keeps(16, player.current == id ? .bold : .medium))
                        Text(item.artist + (item.duration.map { ", " + $0.clock } ?? "")).font(.keeps(14)).foregroundStyle(Color.soft)
                    }.lineLimit(1)
                    Spacer(minLength: 0)
                }.contentShape(Rectangle())
            }.accessibilityHint(saves && !owned ? "Saves it" : "Plays it")
            Group {
                if owned { Glyph("tick", 18).accessibilityElement().accessibilityLabel("\(item.title), in your library") }
                else if let a, a.problem == nil { ProgressView().accessibilityLabel("Saving") }
                else { Button { save(a) } label: { Icon(name: a == nil ? "add" : "refresh", size: 18) }.accessibilityLabel("\(a == nil ? "Save" : "Try again") \(item.title)") }
            }.frame(width: 44, height: 44)
        }.padding(.leading, 20).padding(.trailing, 10).padding(.vertical, 5).buttonStyle(.plain).foregroundStyle(Color.ink)
    }
    private func save(_ a: Adding?) { if let a { if a.problem != nil { library.retry(a.id) } } else { library.add(item) } }
}

struct DiscoverView: View {
    @Environment(Library.self) private var library
    let visible: Bool
    struct Page: Codable { var sections: [DiscoverSection] = []; var charts: [Item] = []; var made = Date.distantPast; var mine: YouTubeAccount.Feed?; var shelves: [Shelf]?; var alike: [Artist]?
        /// What the person liked when this was made.
        var taste: [String]? }
    struct Shelf: Codable, Identifiable { var artist: Artist; var albums: [Album]; var id: String { artist.id } }
    private let account = YouTubeAccount.shared
    @State private var signingIn = false
    @State private var asking = false
    @State private var trouble: String?
    @State private var page = (try? Data(contentsOf: Files.discover)).flatMap { try? JSONDecoder().decode(Page.self, from: $0) } ?? Page()
    @State private var problem: String?
    @State private var busy = false
    @State private var reading = false
    @State private var text = ""
    @State private var found: YouTubeClient.Found?
    @State private var note: String?
    @State private var searching = false

    var body: some View {
        NavigationStack {
            content.toolbar(.hidden, for: .navigationBar).spots()
        }
        .sheet(isPresented: $signingIn) { SignInView() }
        .sheet(isPresented: $asking) { TastesView() }
    }

    private var taste: [String] { (library.saved.genres ?? []) + (library.saved.artists ?? []).map(\.name) }

    private var content: some View {
        ScrollView(showsIndicators: false) {
            VStack(alignment: .leading, spacing: 0) {
                HStack {
                    Text("Discover").font(.keeps(34, .bold)).accessibilityAddTraits(.isHeader)
                    Spacer()
                    if busy { ProgressView().frame(width: 44, height: 44) } else { Button { Task { await load() } } label: { Icon(name: "refresh") }.accessibilityLabel("Refresh") }
                }.padding(.leading, 20).padding(.trailing, 10).padding(.top, 14)
                SearchField(prompt: "Artist, album or song", text: $text, busy: searching) { Task { await search() } }
                    .onChange(of: text) { if text.isEmpty { found = nil; note = nil } }
                if let note { Text(note).foregroundStyle(Color.soft).padding(20) }
                if let found { results(found) } else { suggestions }
            }.padding(.bottom, 20)
        }
        .scrollDismissesKeyboard(.immediately)
        .font(.keeps(16)).foregroundStyle(Color.ink).background { Ground() }
        .refreshable { await load() }
        .onChange(of: account.on) { _, on in if on { Task { await mine() } } else { page.mine = nil; keep() } }
        .task(id: "\(visible) \(taste)") { if visible, page.taste ?? [] != taste || page.made < Date().addingTimeInterval(-6 * 3600) || page.sections.isEmpty || page.shelves == nil || (account.on && page.mine == nil) { Task { await load() } } }   // its own task: leaving the page must not stop it halfway
    }

    @ViewBuilder private func results(_ f: YouTubeClient.Found) -> some View {
        if !f.artists.isEmpty { ArtistShelf(title: "Artists", artists: f.artists) }
        if !f.albums.isEmpty { AlbumShelf(title: "Albums", albums: f.albums) }
        if !f.songs.isEmpty { Heading("Songs"); rows(f.songs, 30, "found") }
    }

    private func search() async {
        let q = text.trimmingCharacters(in: .whitespaces)
        guard !q.isEmpty else { return }
        searching = true; note = nil; defer { searching = false }
        do {
            let f = try await YouTubeClient.shared.everything(q)
            guard q == text.trimmingCharacters(in: .whitespaces) else { return }
            found = f
            if f.artists.isEmpty, f.albums.isEmpty, f.songs.isEmpty { note = "Nothing found. Check the spelling." }
        } catch { note = error.localizedDescription }
    }

    @ViewBuilder private var suggestions: some View {
        if library.saved.genres?.isEmpty != false, library.saved.artists?.isEmpty != false {
            Button("Choose genres and artists you like") { asking = true }.buttonStyle(Pill()).padding(.horizontal, 20).padding(.top, 14)
        }
        ForEach(page.shelves ?? []) { s in AlbumShelf(title: "Albums by \(s.artist.name)", albums: s.albums) }
        if let a = page.alike, !a.isEmpty { ArtistShelf(title: "Artists you might like", artists: a) }
        if account.on {
            if let trouble { Text(trouble).foregroundStyle(Color.soft).padding(.horizontal, 20).padding(.top, 8) }
            if let m = page.mine {
                if !m.music.isEmpty { Heading("Music from your YouTube"); rows(m.music, 30, "music") }
                if !m.podcasts.isEmpty { Heading("Podcasts from your YouTube"); rows(m.podcasts, 10, "podcasts") }
            }
        } else {
            VStack(alignment: .leading, spacing: 12) {
                Text(trouble ?? "Connect your YouTube account to see the music and podcasts YouTube recommends to you.").font(.keeps(15)).fixedSize(horizontal: false, vertical: true)
                Button("Connect YouTube") { signingIn = true }.buttonStyle(Pill(strong: true))
            }.frame(maxWidth: .infinity, alignment: .leading).padding(16).background(Color.raised, in: RoundedRectangle(cornerRadius: 16, style: .continuous)).padding(.horizontal, 20).padding(.top, 12)
        }
        if let problem { Text(problem).foregroundStyle(Color.soft).padding(.horizontal, 20).padding(.top, 8) }
        else if busy, page.charts.isEmpty { Text("Finding songs like your favorites. ").foregroundStyle(Color.soft).padding(.horizontal, 20).padding(.top, 8) }
        ForEach(page.sections) { s in
            Heading(s.title)
            rows(s.items, 8, s.id)
        }
        if !page.charts.isEmpty {
            Heading("Popular right now")
            rows(page.charts, 25, "charts", ranked: true)
        }
    }

    /// The same song can be in several parts of this page, and a list may not hold the same name twice, so each row's name has its part in it.
    private struct Row: Identifiable { let id: String, place: Int, item: Item }
    private func rows(_ items: [Item], _ most: Int, _ part: String, ranked: Bool = false) -> some View {
        ForEach(items.prefix(most).enumerated().map { Row(id: "\(part) \($1.id)", place: $0 + 1, item: $1) }) { ItemRow(item: $0.item, rank: ranked ? $0.place : nil, among: items) }
    }

    /// Favorites count most, then what gets played, then what is new. A little chance keeps it fresh.
    private func seeds() -> [String] {
        let now = Date().timeIntervalSince1970
        let scored = library.tracks.map { t -> (String, Double) in
            var s = library.isLiked(t.id) ? 4.0 : 0
            s += min(6, Double(library.saved.plays[t.id, default: 0]))
            if now - (library.saved.lastPlayed[t.id] ?? 0) < 7 * 86400 { s += 2 }
            if now - t.added < 7 * 86400 { s += 1 }
            return (t.id, s + Double.random(in: 0...3))
        }
        return scored.sorted { $0.1 > $1.1 }.prefix(5).map(\.0)
    }

    private static func plain(_ s: String) -> String { s.lowercased().replacingOccurrences(of: #"[\(\[].*|[^\p{L}\p{N}]"#, with: "", options: .regularExpression) }

    private func keep() { if let d = try? JSONEncoder().encode(page) { try? d.write(to: Files.discover, options: .atomic) } }

    /// What YouTube recommends to the connected account.
    private func mine() async {
        guard account.on, !reading else { return }
        reading = true; defer { reading = false }
        do {
            let f = try await account.feed()
            guard account.on else { return }
            page.mine = f; keep()
            trouble = f.music.isEmpty && f.podcasts.isEmpty ? "YouTube shows no Music part for this account. " + (f.parts?.isEmpty == false ? "It shows: " + f.parts!.prefix(12).joined(separator: ", ") + "." : "If your YouTube history is off, turn it on.") : nil
        } catch { trouble = error.localizedDescription }
    }

    /// Albums of the artists listened to most, without those already here, and artists like them.
    private func artists() async {
        let yt = YouTubeClient.shared, names = library.topArtists
        var shelves: [Shelf] = [], alike: [Artist] = [], known = Set(names.map(Artists.key))
        for name in names.prefix(6) where shelves.count < 4 {
            guard let a = try? await yt.artists(name).first(where: { Artists.matches(name, Artists.key($0.name)) }), !shelves.contains(where: { $0.id == a.id }),
                  let p = try? await yt.artist(a) else { continue }
            let new = p.albums.filter { !library.has($0) }
            if !new.isEmpty { shelves.append(Shelf(artist: a, albums: new)) }
            for x in p.alike.prefix(5) where known.insert(Artists.key(x.name)).inserted { alike.append(x) }
        }
        page.shelves = shelves; page.alike = alike.shuffled()
    }

    private func load() async {
        guard !busy else { return }
        busy = true; defer { busy = false }
        await mine()
        // Once more when the taste changed meanwhile.
        repeat { await fill() } while problem == nil && page.taste ?? [] != taste
    }

    private func fill() async {
        problem = nil
        do {
            let yt = YouTubeClient.shared, liked = taste
            var used = Set(library.tracks.compactMap(\.videoId))
            var names = Set(library.tracks.map { Self.plain($0.title) })
            async let charts = yt.charts()
            var sections: [DiscoverSection] = []
            for id in seeds() {
                guard let t = library.track(id), let v = t.videoId else { continue }
                // Only songs that are new here, each at most once, live versions of owned songs left out.
                let items = try await yt.radio(v).filter { i in
                    guard let v = i.videoId, !used.contains(v), !names.contains(Self.plain(i.title)) else { return false }
                    used.insert(v); names.insert(Self.plain(i.title)); return true
                }.prefix(10)
                if !items.isEmpty { sections.append(DiscoverSection(title: "Because you like \(t.title)", seed: id, items: Array(items))) }
            }
            for g in (library.saved.genres ?? []).shuffled().prefix(4) {
                guard let s = try? await yt.genre(g) else { continue }
                let new = s.filter { i in i.videoId.map { !used.contains($0) && !names.contains(Self.plain(i.title)) } ?? false }.shuffled().prefix(10)
                new.forEach { used.insert($0.videoId!) }
                if !new.isEmpty { sections.append(DiscoverSection(title: g, seed: "genre " + g, items: Array(new))) }
            }
            page.sections = sections; page.taste = liked
            await artists()
            if let c = try? await charts, !c.isEmpty { page.charts = c }
            page.made = Date(); problem = nil
            keep()
        } catch { problem = error.localizedDescription }
    }
}

/// Only the song rows load lazily. With the tall playlist covers in the same lazy stack, iOS keeps changing its guess of the
/// page's height while scrolling, and the app freezes.
struct LibraryView: View {
    @Environment(Library.self) private var library
    @Environment(Player.self) private var player
    @Environment(Picker.self) private var picker
    @Binding var path: NavigationPath
    @State private var find = ""

    var body: some View {
        NavigationStack(path: $path) {
            ScrollView(showsIndicators: false) {
                VStack(alignment: .leading, spacing: 0) {
                    HStack {
                        Text("Library").font(.keeps(34, .bold)).accessibilityAddTraits(.isHeader)
                        Spacer()
                        Button { picker.create(with: nil) } label: { Icon(name: "folder-plus") }.accessibilityLabel("New playlist")
                    }.padding(.leading, 20).padding(.trailing, 10).padding(.top, 14)
                    SearchField(prompt: "Search your library", text: $find)
                    if find.isEmpty { lists } else { results }
                }.padding(.bottom, 20)
            }
            .scrollDismissesKeyboard(.immediately)
            .font(.keeps(16)).foregroundStyle(Color.ink).background { Ground() }
            .toolbar(.hidden, for: .navigationBar).spots()
        }
    }

    /// Lists first, because there are few of them, then songs.
    @ViewBuilder private var results: some View {
        let lists = library.playlists.filter { $0.name.localizedStandardContains(find) }
        let songs = library.newest.filter { ($0.title + " " + $0.artist).localizedStandardContains(find) }
        if lists.isEmpty, songs.isEmpty { Text("Nothing matches. To look on YouTube Music, open Discover.").foregroundStyle(Color.soft).padding(20) }
        if !lists.isEmpty { Heading("Albums and playlists"); grid(lists) }
        if !songs.isEmpty { Heading("Songs"); LazyVStack(spacing: 0) { ForEach(songs) { t in SongRow(track: t) { player.play(library.around(t.id, songs), from: t.id) } } } }
    }

    private func door(_ name: String, _ icon: String, _ words: String, _ to: Spot) -> some View {
        NavigationLink(value: to) {
            HStack(spacing: 14) {
                Glyph(icon, 20).frame(width: 46, height: 46).background(Color.raised, in: RoundedRectangle(cornerRadius: 12, style: .continuous)).accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) { Text(name).font(.keeps(18, .medium)); Text(words).font(.keeps(14)).foregroundStyle(Color.soft) }
                Spacer(minLength: 0)
                Glyph("right", 13).foregroundStyle(Color.soft).accessibilityHidden(true)
            }.padding(.horizontal, 20).padding(.vertical, 6).contentShape(Rectangle())
        }.buttonStyle(.plain)
    }

    @ViewBuilder private var lists: some View {
        let albums = library.playlists.filter(\.isAlbum), own = library.playlists.filter { !$0.isAlbum }, videos = library.newest.filter { Videos.shared.here.contains($0.id) }
        let new = Array(library.newest.prefix(6))
        if !new.isEmpty {
            HStack(alignment: .bottom, spacing: 0) {
                Heading("Recently added")
                if library.tracks.count > 6 { NavigationLink("Show all", value: Spot.added).font(.keeps(15, .medium)).foregroundStyle(Color.soft).frame(minHeight: 44).padding(.trailing, 20).accessibilityLabel("Show all recently added") }
            }
            ForEach(new) { t in SongRow(track: t) { player.play(library.around(t.id, library.newest), from: t.id) } }
        }
        VStack(spacing: 0) {
            door("Songs", "volume-2", library.countWords, .songs)
            door("Artists", "user-circle", "From A to Z", .artists)
        }.padding(.top, 14)
        if !albums.isEmpty { Heading("Albums"); grid(albums) }
        if !videos.isEmpty {
            Heading("Videos")
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(alignment: .top, spacing: 14) {
                    ForEach(videos) { t in
                        Button { Player.shared.watch(t, among: videos.map(\.id)) } label: {
                            VStack(alignment: .leading, spacing: 3) {
                                Cover(id: t.id, radius: 10).frame(width: 138).overlay { Glyph("play", 17, fill: true).foregroundStyle(.white).frame(width: 44, height: 44).background(.black.opacity(0.55), in: Circle()) }
                                Text(t.title).font(.keeps(15, .medium)).padding(.top, 5)
                                Text(t.artist).font(.keeps(13)).foregroundStyle(Color.soft)
                            }.lineLimit(1).frame(width: 138)
                        }.buttonStyle(.plain).accessibilityLabel("Video, \(t.title)")
                    }
                }.padding(.horizontal, 20).padding(.top, 4)
            }
        }
        if !own.isEmpty { Heading("Playlists"); grid(own) }
    }

    private func grid(_ all: [Playlist]) -> some View {
        VStack(spacing: 18) {
            ForEach(Array(stride(from: 0, to: all.count, by: 2)), id: \.self) { i in
                HStack(alignment: .top, spacing: 16) {
                    tile(all[i])
                    if i + 1 < all.count { tile(all[i + 1]) } else { Color.clear.frame(maxWidth: .infinity, maxHeight: 0) }
                }
            }
        }.buttonStyle(.plain).padding(.horizontal, 20).padding(.top, 8)
    }

    private func tile(_ p: Playlist) -> some View {
        NavigationLink(value: p.id.uuidString) {
            VStack(alignment: .leading, spacing: 2) {
                ArtCover(art: p.art, radius: 16)
                Text(p.name).font(.keeps(16, .medium)).lineLimit(1).padding(.top, 8)
                Text(p.songs.count.songs).font(.keeps(14)).foregroundStyle(Color.soft)
            }.frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

struct PlaylistView: View {
    @Environment(Library.self) private var library
    @Environment(Player.self) private var player
    @Environment(\.dismiss) private var dismiss
    let id: String
    @State private var renaming = false
    @State private var deleting = false
    @State private var editing = false
    @State private var name = ""

    var body: some View {
        let list = UUID(uuidString: id).flatMap { library.playlist($0) }
        let title = list?.name ?? "Favorites"
        let songs = library.songs(list?.songs ?? library.saved.likes), ids = songs.map(\.id)
        let allHere = songs.allSatisfy { library.isHere($0.id) }
        Pinned { ScrollView(showsIndicators: false) {
            VStack(alignment: .leading, spacing: 0) {
                Button { if list != nil { editing = true } } label: { ArtCover(art: list?.art ?? .favorites, radius: 22, side: 240).frame(width: 236).frame(maxWidth: .infinity) }
                    .buttonStyle(.plain).disabled(list == nil).accessibilityElement().accessibilityLabel(list == nil ? "Cover" : "Edit cover").accessibilityAddTraits(list == nil ? [] : .isButton)
                Text(title).font(.keeps(34, .bold)).padding(.horizontal, 20).padding(.top, 20)
                Text(songs.isEmpty ? "No songs yet" : "\(songs.count.songs), \(songs.reduce(0) { $0 + $1.duration }.clock)").font(.keeps(15)).foregroundStyle(Color.soft).padding(.horizontal, 20)
                if songs.isEmpty {
                    Text(list == nil ? "Tap the heart on any song and it lands here." : "Hold the heart on any song, slide to \(title) and let go.").foregroundStyle(Color.soft).padding(20)
                } else {
                    HStack(spacing: 8) {
                        Button("Play") { player.play(ids, shuffle: false) }.buttonStyle(Pill(strong: true))
                        Button("Shuffle") { player.play(ids, shuffle: true) }.buttonStyle(Pill())
                        Button(allHere ? "Remove downloads" : "Download") { allHere ? library.offload(ids) : library.bring(ids) }.buttonStyle(Pill())
                    }.padding(.horizontal, 20).padding(.vertical, 16)
                    LazyVStack(spacing: 0) { ForEach(songs) { t in SongRow(track: t, remove: { if let list { library.toggle(t.id, in: list.id) } else { library.toggleLike(t.id) } }, place: list == nil ? "Favorites" : "playlist") { player.play(ids, from: t.id) } } }
                }
            }.padding(.bottom, 20)
        } } more: {
            if let list {
                Menu {
                    Button("Edit cover", image: ImageResource(name: "i.paintbrush", bundle: .main)) { editing = true }
                    Button("Rename", image: ImageResource(name: "i.edit", bundle: .main)) { name = list.name; renaming = true }
                    Button("Delete playlist", image: ImageResource(name: "i.bin", bundle: .main), role: .destructive) { deleting = true }
                } label: { Icon(name: "more-horizontal") }.accessibilityLabel("More")
            }
        }
        .font(.keeps(16)).foregroundStyle(Color.ink).background { Ground() }.toolbar(.hidden, for: .navigationBar)
        .sheet(isPresented: $editing) { if let list { ArtEditor(playlist: list) } }
        .alert("Rename playlist", isPresented: $renaming) {
            TextField("Name", text: $name)
            Button("Cancel", role: .cancel) {}
            Button("Rename") { if let list { library.rename(list.id, to: name) } }
        }
        .confirmationDialog("Delete \(title)? The songs stay in your library.", isPresented: $deleting, titleVisibility: .visible) {
            Button("Delete playlist", role: .destructive) { if let list { dismiss(); library.deletePlaylist(list.id) } }
        }
    }
}
