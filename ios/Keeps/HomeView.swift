import SwiftUI

/// Pages reached from Home and Library, besides playlists.
enum Spot: Hashable { case recent, added, songs, artists, artist(String), mix }

extension View {
    /// Where the links on Home and in Library lead.
    func spots() -> some View {
        navigationDestination(for: String.self) { PlaylistView(id: $0) }
            .navigationDestination(for: Album.self) { AlbumView(album: $0) }
            .navigationDestination(for: Artist.self) { ArtistView(artist: $0) }
            .navigationDestination(for: Spot.self) { s in
                switch s {
                case .recent: RecentView()
                case .added: AddedView()
                case .songs: SongsView()
                case .artists: ArtistsView()
                case .artist(let name): OwnArtistView(name: name)
                case .mix: MixView()
                }
            }
    }
}

struct HomeView: View {
    @Environment(Library.self) private var library
    @Environment(Player.self) private var player
    @State private var profile = false

    var body: some View {
        NavigationStack {
            ScrollView(showsIndicators: false) {
                VStack(alignment: .leading, spacing: 0) {
                    HStack {
                        Text("Home").font(.keeps(34, .bold)).accessibilityAddTraits(.isHeader)
                        Spacer()
                        Button { profile = true } label: { Avatar().frame(width: 44, height: 44).contentShape(Rectangle()) }.buttonStyle(.plain).accessibilityElement().accessibilityAddTraits(.isButton).accessibilityLabel("Profile")
                    }.padding(.leading, 20).padding(.trailing, 10).padding(.top, 14)
                    if library.tracks.isEmpty { empty } else { FavoritesPanel().padding(.top, 12) }
                    played
                    if let year = Listening.shared.season { YearCard(year: year) }
                    MixCard()
                    let most = Array(library.mostPlayed.prefix(12))
                    if most.count > 2 { Heading("Most played"); shelf(most) }
                }.padding(.bottom, 20)
            }
            .font(.keeps(16)).foregroundStyle(Color.ink).background { Ground() }
            .toolbar(.hidden, for: .navigationBar).spots()
        }
        .task { await Listening.shared.load() }
        .sheet(isPresented: $profile) { ProfileView() }
    }

    private var empty: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Copy a link to a song or playlist from YouTube or Spotify, then tap Add. It is saved on this iPhone with its name and cover.")
            Text("Coming from Spotify? Tap the round picture at the top right, then Move from Spotify.")
        }
            .font(.keeps(18)).foregroundStyle(Color.soft).padding(20)
    }

    /// Before anything was played, the newest songs stand in.
    @ViewBuilder private var played: some View {
        let last = library.recent
        if last.isEmpty {
            let new = Array(library.newest.prefix(6))
            if !new.isEmpty { Heading("Recently added"); ForEach(new) { t in SongRow(track: t) { player.play(library.around(t.id, new), from: t.id) } } }
        } else {
            HStack(alignment: .bottom, spacing: 0) {
                Heading("Recently played")
                if last.count > 6 { NavigationLink("Show all", value: Spot.recent).font(.keeps(15, .medium)).foregroundStyle(Color.soft).frame(minHeight: 44).padding(.trailing, 20).accessibilityLabel("Show all recently played") }
            }
            ForEach(last.prefix(6)) { RecentRow(track: $0, among: last) }
        }
    }

    private func shelf(_ songs: [Track]) -> some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(alignment: .top, spacing: 14) {
                ForEach(songs) { t in
                    Button { player.play(library.around(t.id, songs), from: t.id) } label: {
                        VStack(alignment: .leading, spacing: 3) {
                            Cover(id: t.id, radius: 10).frame(width: 138)
                            Text(t.title).font(.keeps(15, .medium)).padding(.top, 5)
                            Text(t.artist).font(.keeps(13)).foregroundStyle(Color.soft)
                        }.lineLimit(1).frame(width: 138)
                    }.buttonStyle(.plain)
                }
            }.padding(.horizontal, 20).padding(.top, 4)
        }
    }
}

/// Favorites, first thing on Home: play them at once, leaf through them in place, or open the whole list by its name.
struct FavoritesPanel: View {
    @Environment(Library.self) private var library
    @Environment(Player.self) private var player
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let songs = library.songs(library.saved.likes), ids = songs.map(\.id), deep = scheme == .dark ? 0.40 : 0.24
        VStack(spacing: 0) {
            HStack(spacing: 4) {
                NavigationLink(value: Library.favorites) {
                    HStack(spacing: 12) {
                        ArtCover(art: .favorites, radius: 11, side: 48).frame(width: 48)
                        VStack(alignment: .leading, spacing: 1) {
                            HStack(spacing: 6) { Text("Favorites").font(.keeps(22, .bold)); Glyph("right", 12) }
                            Text(songs.isEmpty ? "No songs yet" : songs.count.songs).font(.keeps(14)).foregroundStyle(Color.soft)
                        }
                        Spacer(minLength: 0)
                    }.contentShape(Rectangle())
                }.buttonStyle(.plain).accessibilityHint("Opens the whole list")
                if !songs.isEmpty {
                    Button { player.play(ids, shuffle: true) } label: { Icon(name: "shuffle") }.buttonStyle(.plain).accessibilityLabel("Shuffle Favorites")
                    Button { player.play(ids, shuffle: false) } label: { Glyph("play", 18, fill: true).foregroundStyle(Color.ground).frame(width: 46, height: 46).background(Color.accent, in: Circle()) }
                        .buttonStyle(.plain).accessibilityLabel("Play Favorites")
                }
            }.padding(.leading, 14).padding(.trailing, 12).padding(.vertical, 12)
            // Always this high, so a new favorite never moves the rows below. Half a row shows at the end, so the list looks like it goes on.
            ScrollView(showsIndicators: false) {
                LazyVStack(spacing: 0) {
                    ForEach(songs) { t in SongRow(track: t, swipes: false, inset: 14) { player.play(ids, from: t.id, shuffle: false) } }
                    if songs.count < 3 { Text("Tap the heart on a song and it lands here.").font(.keeps(15)).foregroundStyle(Color.soft).frame(maxWidth: .infinity, alignment: .leading).padding(14) }
                }
            }
            .scrollBounceBehavior(.basedOnSize).frame(height: 62 * 3.5).accessibilityIdentifier("favorites")
        }
        .background { LinearGradient(colors: [Color.heart.opacity(deep), Color.heart.opacity(deep * 0.4)], startPoint: .topLeading, endPoint: .bottomTrailing) }
        .clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous)).padding(.horizontal, 14)
    }
}

/// A song in Recently played. A swipe takes it out of there and nowhere else.
struct RecentRow: View {
    @Environment(Library.self) private var library
    @Environment(Player.self) private var player
    let track: Track
    let among: [Track]
    var body: some View {
        SongRow(track: track, remove: { library.hideRecent(track.id) }, place: "Recently played") { player.play(library.around(track.id, among), from: track.id) }
    }
}

struct RecentView: View {
    @Environment(Library.self) private var library
    var body: some View {
        let last = library.recent
        Page("Recently played") { LazyVStack(spacing: 0) { ForEach(last) { RecentRow(track: $0, among: last) } } }
    }
}

struct AddedView: View {
    @Environment(Library.self) private var library
    @Environment(Player.self) private var player
    var body: some View {
        let new = library.newest
        Page("Recently added") { LazyVStack(spacing: 0) { ForEach(new) { t in SongRow(track: t) { player.play(library.around(t.id, new), from: t.id) } } } }
    }
}

/// A page with a way back, a large name, and whatever it holds.
struct Page<Content: View>: View {
    let title: String
    let content: Content
    init(_ title: String, @ViewBuilder _ content: () -> Content) { self.title = title; self.content = content() }
    var body: some View {
        Pinned { ScrollView(showsIndicators: false) {
            VStack(alignment: .leading, spacing: 0) {
                Text(title).font(.keeps(34, .bold)).accessibilityAddTraits(.isHeader).padding(.horizontal, 20).padding(.bottom, 8)
                content
            }.padding(.bottom, 20)
        } }
        .scrollDismissesKeyboard(.immediately)
        .font(.keeps(16)).foregroundStyle(Color.ink).background { Ground() }.toolbar(.hidden, for: .navigationBar)
    }
}
