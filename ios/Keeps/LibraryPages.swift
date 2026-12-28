import SwiftUI

/// Every song in the library.
struct SongsView: View {
    @Environment(Library.self) private var library
    @Environment(Player.self) private var player
    @AppStorage("songOrder") private var order = 0
    @State private var onlyHere = false
    private static let orders = ["Newest first", "Title", "Artist", "Most played"]

    var body: some View {
        let all = shown, ids = all.map(\.id)
        Page("Songs") {
            Text(library.countWords)
                .font(.keeps(15)).foregroundStyle(Color.soft).padding(.horizontal, 20)
            HStack(spacing: 8) {
                Button("Play") { player.play(ids, shuffle: false) }.buttonStyle(Pill(strong: true))
                Button("Shuffle") { player.play(ids, shuffle: true) }.buttonStyle(Pill())
            }.padding(.horizontal, 20).padding(.top, 14).disabled(all.isEmpty)
            HStack {
                Menu {
                    SwiftUI.Picker("Order", selection: $order) { ForEach(Self.orders.indices, id: \.self) { Text(Self.orders[$0]).tag($0) } }
                } label: { HStack(spacing: 6) { Text(Self.orders[order]).font(.keeps(15, .medium)); Glyph("down", 11) }.frame(height: 44).contentShape(Rectangle()) }.accessibilityLabel("Order: \(Self.orders[order])")
                Spacer()
                Button { onlyHere.toggle() } label: { HStack(spacing: 6) { if onlyHere { Glyph("tick", 14) }; Text("Downloaded") }.font(.keeps(14, .medium)).padding(.horizontal, 14).frame(height: 34).foregroundStyle(onlyHere ? Color.ground : Color.ink).background(onlyHere ? Color.accent : Color.raised, in: Capsule()).frame(height: 44) }.buttonStyle(.plain).accessibilityAddTraits(onlyHere ? .isSelected : [])
            }.padding(.horizontal, 20).padding(.vertical, 6)
            if all.isEmpty { Text("No songs here yet.").foregroundStyle(Color.soft).padding(20) }
            // With only the downloaded ones showing, nothing else may slip into what plays.
            LazyVStack(spacing: 0) { ForEach(all) { t in SongRow(track: t) { player.play(onlyHere ? ids : library.around(t.id, all), from: t.id) } } }
        }
    }

    private var shown: [Track] {
        let all = library.newest.filter { !onlyHere || library.isHere($0.id) }
        switch order {
        case 1: return all.sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
        case 2: return all.sorted { ($0.artist + $0.title).localizedStandardCompare($1.artist + $1.title) == .orderedAscending }
        case 3: return all.sorted { library.saved.plays[$0.id, default: 0] > library.saved.plays[$1.id, default: 0] }
        default: return all
        }
    }
}

/// Everyone in the library, by name.
struct ArtistsView: View {
    @Environment(Library.self) private var library
    var body: some View {
        let all = Artists.everyone(library.newest.map { ($0.id, $0.artist) })
        Page("Artists") {
            if all.isEmpty { Text("No songs here yet.").foregroundStyle(Color.soft).padding(20) }
            LazyVStack(spacing: 0) {
                ForEach(all) { g in
                    NavigationLink(value: Spot.artist(g.name)) {
                        HStack(spacing: 14) {
                            Cover(id: g.songs.first, radius: 27).frame(width: 54, height: 54)
                            VStack(alignment: .leading, spacing: 3) { Text(g.name).font(.keeps(17, .medium)).lineLimit(1); Text(g.songs.count.songs).font(.keeps(14)).foregroundStyle(Color.soft) }
                            Spacer(minLength: 0)
                            Glyph("right", 13).foregroundStyle(Color.soft)
                        }.padding(.horizontal, 20).padding(.vertical, 6).contentShape(Rectangle())
                    }.buttonStyle(.plain)
                }
            }
        }
    }
}

/// One artist: the songs that are here, then everything else YouTube Music has.
struct OwnArtistView: View {
    @Environment(Library.self) private var library
    @Environment(Player.self) private var player
    let name: String
    @State private var page: YouTubeClient.ArtistPage?
    @State private var problem: String?

    var body: some View {
        let key = Artists.key(name), songs = library.newest.filter { Artists.matches($0.artist, key) }, ids = songs.map(\.id)
        Page(name) {
            if !songs.isEmpty {
                HStack(spacing: 8) {
                    Button("Play") { player.play(ids, shuffle: false) }.buttonStyle(Pill(strong: true))
                    Button("Shuffle") { player.play(ids, shuffle: true) }.buttonStyle(Pill())
                }.padding(.horizontal, 20).padding(.vertical, 8)
                LazyVStack(spacing: 0) { ForEach(songs) { t in SongRow(track: t) { player.play(ids, from: t.id) } } }
            }
            if let page { ArtistShelves(page: page) }
            else if let problem { Text(problem).foregroundStyle(Color.soft).padding(20) } else { ProgressView().frame(maxWidth: .infinity).padding(30) }
        }
        .task {
            guard page == nil else { return }
            do {
                let yt = YouTubeClient.shared
                guard let a = try await yt.artists(name).first(where: { Artists.matches(name, Artists.key($0.name)) }) else { problem = "YouTube Music has no page for \(name)."; return }
                page = try await yt.artist(a)
            } catch { problem = error.localizedDescription }
        }
    }
}
