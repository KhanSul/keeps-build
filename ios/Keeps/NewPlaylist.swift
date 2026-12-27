import SwiftUI

/// Name a playlist, or take a ready one: artists with several songs here are suggested, never added on their own.
struct NewPlaylistView: View {
    @Environment(Library.self) private var library
    @Environment(\.dismiss) private var dismiss
    /// The song that goes into it, when this was opened from a song.
    let song: String?
    @State private var name = ""
    @FocusState private var typing: Bool

    var body: some View {
        let artist = song.flatMap { library.track($0)?.artist }
        let groups = library.suggestedArtists.filter { g in artist.map { Artists.matches($0, g.id) } ?? true }
        ScrollView(showsIndicators: false) {
            LazyVStack(alignment: .leading, spacing: 0) {
                HStack {
                    Button("Cancel") { dismiss() }.font(.keeps(17)).frame(minHeight: 44)
                    Spacer()
                    Text("New playlist").font(.keeps(17, .bold)).accessibilityAddTraits(.isHeader)
                    Spacer()
                    Button("Create", action: create).font(.keeps(17, .bold)).frame(minHeight: 44).disabled(blank).foregroundStyle(blank ? Color.soft : Color.ink)
                }.padding(.horizontal, 20).padding(.top, 12)
                TextField("Name", text: $name).font(.keeps(17)).focused($typing).submitLabel(.done).onSubmit(create)
                    .padding(.horizontal, 16).frame(height: 50).background(Color.raised, in: RoundedRectangle(cornerRadius: 14, style: .continuous)).padding(20)
                if !groups.isEmpty {
                    Heading("From your artists").padding(.top, -20)
                    Text("Songs you save later by the same artist join by themselves.").font(.keeps(14)).foregroundStyle(Color.soft).padding(.horizontal, 20).padding(.bottom, 8)
                    ForEach(groups) { g in
                        Button { library.newPlaylist(g.name, with: g.songs, artist: g.id); dismiss() } label: {
                            HStack(spacing: 14) {
                                Cover(id: g.songs.first, radius: 28).frame(width: 56, height: 56)
                                VStack(alignment: .leading, spacing: 3) { Text(g.name).font(.keeps(17, .medium)).lineLimit(1); Text(g.songs.count.songs).font(.keeps(14)).foregroundStyle(Color.soft) }
                                Spacer(minLength: 0)
                                Glyph("add", 18).frame(width: 44, height: 44)
                            }.padding(.leading, 20).padding(.trailing, 10).padding(.vertical, 6).contentShape(Rectangle())
                        }.buttonStyle(.plain).accessibilityLabel("\(g.name), \(g.songs.count.songs)").accessibilityHint("Creates a playlist")
                    }
                }
            }.padding(.bottom, 24)
        }
        .foregroundStyle(Color.ink).background(Color.ground).presentationBackground(Color.ground).presentationDetents([.medium, .large])
        .onAppear { typing = groups.isEmpty }
    }

    private var blank: Bool { name.trimmingCharacters(in: .whitespaces).isEmpty }
    private func create() { if !blank { library.newPlaylist(name, with: song.map { [$0] } ?? []); dismiss() } }
}
