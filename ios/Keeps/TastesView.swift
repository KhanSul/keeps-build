import SwiftUI

/// What the person likes. Asked once at the start, where it can be skipped, and changed later in Profile.
struct TastesView: View {
    @Environment(Library.self) private var library
    @Environment(\.dismiss) private var dismiss
    var first = false
    @State private var genres: [String] = Library.shared.saved.genres ?? []
    @State private var artists: [Artist] = Library.shared.saved.artists ?? []
    @State private var text = ""
    @State private var found: [Artist] = []
    @State private var searching = false
    @State private var note: String?

    var body: some View {
        NavigationStack {
            ScrollView(showsIndicators: false) {
                VStack(alignment: .leading, spacing: 0) {
                    Text(first ? "What do you like?" : "Your taste").font(.keeps(34, .bold)).accessibilityAddTraits(.isHeader).padding(.horizontal, 20).padding(.top, 20)
                    Text("It shapes Discover and New for you. Change it any time in Profile.").foregroundStyle(Color.soft).padding(.horizontal, 20).padding(.top, 6)
                    Heading("Genres")
                    Flow(spacing: 8) {
                        ForEach(Taste.genres, id: \.self) { g in
                            Chip(name: g, on: genres.contains(g)) { if let i = genres.firstIndex(of: g) { genres.remove(at: i) } else { genres.append(g) } }
                        }
                    }.padding(.horizontal, 20)
                    Heading("Favorite artists")
                    if !artists.isEmpty {
                        Flow(spacing: 8) { ForEach(artists) { a in Chip(name: a.name, on: true) { artists.removeAll { $0.id == a.id } } } }.padding(.horizontal, 20).padding(.bottom, 8)
                    }
                    SearchField(prompt: "Find an artist", text: $text, busy: searching) { Task { await search() } }
                        .onChange(of: text) { if text.isEmpty { found = []; note = nil } }
                    if let note { Text(note).foregroundStyle(Color.soft).padding(20) }
                    ForEach(found.filter { f in !artists.contains { $0.id == f.id } }) { a in
                        Button { artists.append(a); text = ""; found = [] } label: {
                            HStack(spacing: 14) {
                                WebCover(url: a.art).frame(width: 46, height: 46).clipShape(Circle())
                                Text(a.name).font(.keeps(17, .medium)).lineLimit(1)
                                Spacer(minLength: 0); Glyph("add", 18)
                            }.padding(.horizontal, 20).padding(.vertical, 5).contentShape(Rectangle())
                        }.buttonStyle(.plain).accessibilityLabel("Add \(a.name)")
                    }
                }.padding(.bottom, 40)
            }
            .scrollDismissesKeyboard(.immediately)
            .font(.keeps(16)).foregroundStyle(Color.ink).background(Color.ground)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button(first ? "Skip" : "Cancel") { if first { library.taste(genres: [], artists: []); Task { await Weekly.shared.refresh() } }; dismiss() }.font(.keeps(17)) }
                ToolbarItem(placement: .confirmationAction) { Button("Done") {
                    let changed = genres != library.saved.genres ?? [] || artists != library.saved.artists ?? []
                    library.taste(genres: genres, artists: artists); dismiss(); Task { await Weekly.shared.refresh(again: changed) }
                }.font(.keeps(17, .bold)) }
            }
        }.interactiveDismissDisabled(first)
    }

    private func search() async {
        let q = text.trimmingCharacters(in: .whitespaces)
        guard !q.isEmpty else { return }
        searching = true; note = nil; defer { searching = false }
        do {
            let all = try await YouTubeClient.shared.artists(q)
            guard q == text.trimmingCharacters(in: .whitespaces) else { return }
            found = Array(all.prefix(6)); if all.isEmpty { note = "Nothing found. Check the spelling." }
        } catch { note = error.localizedDescription }
    }
}

struct Chip: View {
    let name: String
    let on: Bool
    let tap: () -> Void
    var body: some View {
        Button(action: tap) {
            Text(name).font(.keeps(16, .medium)).lineLimit(1).padding(.horizontal, 16).frame(minHeight: 44)
                .foregroundStyle(on ? Color.ground : Color.ink).background(on ? Color.ink : Color.raised, in: Capsule())
        }.buttonStyle(.plain).accessibilityAddTraits(on ? .isSelected : [])
    }
}

/// Lays chips out in rows, as many to a row as fit.
struct Flow: Layout {
    var spacing: CGFloat = 8
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let w = proposal.width ?? .infinity, p = places(subviews, w)
        return CGSize(width: w.isFinite ? w : (p.map(\.maxX).max() ?? 0), height: p.map(\.maxY).max() ?? 0)
    }
    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        for (v, r) in zip(subviews, places(subviews, bounds.width)) { v.place(at: CGPoint(x: bounds.minX + r.minX, y: bounds.minY + r.minY), proposal: ProposedViewSize(r.size)) }
    }
    private func places(_ all: Subviews, _ width: CGFloat) -> [CGRect] {
        var x: CGFloat = 0, y: CGFloat = 0, tall: CGFloat = 0
        return all.map { v in
            var s = v.sizeThatFits(.unspecified); s.width = min(s.width, width)
            if x > 0, x + s.width > width { x = 0; y += tall + spacing; tall = 0 }
            defer { x += s.width + spacing; tall = max(tall, s.height) }
            return CGRect(origin: CGPoint(x: x, y: y), size: s)
        }
    }
}
