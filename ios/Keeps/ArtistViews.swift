import SwiftUI

/// Album covers side by side. Tapping one shows its songs first, so twenty of them never download by accident.
struct AlbumShelf: View {
    let title: String
    let albums: [Album]
    var body: some View {
        Heading(title)
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(alignment: .top, spacing: 14) { ForEach(albums) { AlbumTile(album: $0) } }.padding(.horizontal, 20).padding(.top, 4)
        }
    }
}

struct AlbumTile: View {
    @Environment(Library.self) private var library
    let album: Album
    var body: some View {
        NavigationLink(value: album) {
            VStack(alignment: .leading, spacing: 3) {
                WebCover(url: album.art, radius: 12).frame(width: 150)
                    .overlay(alignment: .bottomTrailing) {
                        if library.has(album) { Glyph("tick", 13).foregroundStyle(Color.ground).frame(width: 28, height: 28).background(Color.ink, in: Circle()).padding(8).accessibilityElement().accessibilityLabel("In your library") }
                    }
                Text(album.title).font(.keeps(15, .medium)).padding(.top, 5)
                Text([album.artist, album.year ?? ""].filter { !$0.isEmpty }.joined(separator: ", ")).font(.keeps(13)).foregroundStyle(Color.soft)
            }.lineLimit(1).frame(width: 150, alignment: .leading)
        }.buttonStyle(.plain)
    }
}

struct ArtistShelf: View {
    let title: String
    let artists: [Artist]
    var body: some View {
        Heading(title)
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(alignment: .top, spacing: 14) {
                ForEach(artists) { a in
                    NavigationLink(value: a) {
                        VStack(spacing: 8) { WebCover(url: a.art, radius: 52).frame(width: 104); Text(a.name).font(.keeps(14, .medium)).lineLimit(1) }.frame(width: 104)
                    }.buttonStyle(.plain)
                }
            }.padding(.horizontal, 20).padding(.top, 4)
        }
    }
}

private struct Back: View {
    @Environment(\.dismiss) private var dismiss
    var body: some View { Button { dismiss() } label: { Icon(name: "left") }.accessibilityLabel("Back").padding(.horizontal, 8) }
}

struct AlbumView: View {
    @Environment(Library.self) private var library
    @Environment(Player.self) private var player
    let album: Album
    @State private var songs: [Item] = []
    @State private var problem: String?

    var body: some View {
        ScrollView(showsIndicators: false) {
            VStack(alignment: .leading, spacing: 0) {
                Back()
                WebCover(url: album.art, radius: 22).frame(width: 236).frame(maxWidth: .infinity)
                Text(album.title).font(.keeps(30, .bold)).padding(.horizontal, 20).padding(.top, 20)
                Text(([album.artist, album.year ?? ""].filter { !$0.isEmpty } + (songs.isEmpty ? [] : [songs.count.songs])).joined(separator: ", ")).font(.keeps(15)).foregroundStyle(Color.soft).padding(.horizontal, 20)
                download.padding(.horizontal, 20).padding(.vertical, 16)
                if let problem { Text(problem).foregroundStyle(Color.soft).padding(20) } else if songs.isEmpty { ProgressView().frame(maxWidth: .infinity).padding(30) }
                LazyVStack(spacing: 0) { ForEach(songs) { ItemRow(item: $0, among: songs) } }
            }.padding(.bottom, 20)
        }
        .font(.keeps(16)).foregroundStyle(Color.ink).background(Color.ground).toolbar(.hidden, for: .navigationBar)
        .task { do { songs = try await YouTubeClient.shared.list(album.list).items } catch { problem = error.localizedDescription } }
    }

    /// Saved or not, the album can be played.
    private var play: some View {
        Button("Play") { let ids = library.visit(songs); if let first = ids.first { player.play(ids, from: first, shuffle: false) } }.buttonStyle(Pill(strong: true)).disabled(songs.isEmpty)
    }

    @ViewBuilder private var download: some View {
        if let a = library.saved.adding.first(where: { $0.list == album.list }), !library.finished(a) {
            let total = a.playlist.flatMap { library.playlist($0)?.songs.count }
            if let p = a.problem { Text(p).foregroundStyle(Color.soft); Button("Try again") { library.retry(a.id) }.buttonStyle(Pill(strong: true)).padding(.top, 8) }
            else { HStack(spacing: 10) { ProgressView(); Text(total.map { "\($0 - library.left(a)) of \($0.songs) saved" } ?? "Starting") }.frame(minHeight: 46) }
        } else if library.has(album) {
            HStack(spacing: 14) { play; HStack(spacing: 8) { Glyph("tick", 18); Text("In your library") }.accessibilityElement(children: .combine) }.frame(minHeight: 46)
        } else {
            HStack(spacing: 8) { play; Button("Download album") { library.add(list: album.list, title: album.title) }.buttonStyle(Pill()) }
        }
    }
}

struct ArtistShelves: View {
    let page: YouTubeClient.ArtistPage
    var body: some View {
        if !page.songs.isEmpty { Heading("Top songs"); ForEach(page.songs) { ItemRow(item: $0, among: page.songs) } }
        if !page.albums.isEmpty { AlbumShelf(title: "Albums", albums: page.albums) }
        if !page.singles.isEmpty { AlbumShelf(title: "Singles and EPs", albums: page.singles) }
        if !page.alike.isEmpty { ArtistShelf(title: "Fans also like", artists: page.alike) }
    }
}

struct ArtistView: View {
    let artist: Artist
    @State private var page: YouTubeClient.ArtistPage?
    @State private var problem: String?

    var body: some View {
        ScrollView(showsIndicators: false) {
            VStack(alignment: .leading, spacing: 0) {
                Back()
                WebCover(url: artist.art, radius: 80).frame(width: 160).frame(maxWidth: .infinity)
                Text(artist.name).font(.keeps(30, .bold)).multilineTextAlignment(.center).frame(maxWidth: .infinity).padding(.horizontal, 20).padding(.top, 16)
                if let page {
                    ArtistShelves(page: page)
                    if page.albums.isEmpty, page.songs.isEmpty, page.singles.isEmpty { Text("YouTube Music has no songs by \(artist.name).").foregroundStyle(Color.soft).padding(20) }
                } else if let problem { Text(problem).foregroundStyle(Color.soft).padding(20) } else { ProgressView().frame(maxWidth: .infinity).padding(30) }
            }.padding(.bottom, 20)
        }
        .font(.keeps(16)).foregroundStyle(Color.ink).background(Color.ground).toolbar(.hidden, for: .navigationBar)
        .task { do { page = try await YouTubeClient.shared.artist(artist) } catch { problem = error.localizedDescription } }
    }
}
