import SwiftUI

/// Opens already working: a copied link starts saving without another tap.
struct AddView: View {
    @Environment(Library.self) private var library
    @Environment(Player.self) private var player
    @Environment(\.dismiss) private var dismiss
    /// Closes Add and shows a playlist.
    let show: (UUID) -> Void
    @State private var text = ""
    @State private var found: [Item] = []
    @State private var searching = false
    @State private var note: String?
    @AppStorage("askedToPaste") private var asked = false
    @AppStorage("pasteTipDone") private var tipDone = false

    var body: some View {
        ScrollView(showsIndicators: false) {
            VStack(alignment: .leading, spacing: 0) {
                HStack {
                    Text("Add songs").font(.keeps(28, .bold)).accessibilityAddTraits(.isHeader)
                    Spacer()
                    Button("Done") { dismiss() }.font(.keeps(17, .medium)).frame(minHeight: 44)
                }.padding(.horizontal, 20).padding(.top, 18)
                HStack(spacing: 10) {
                    Glyph("search", 18).foregroundStyle(Color.soft)
                    TextField("Paste a link or search by name", text: $text).autocorrectionDisabled().textInputAutocapitalization(.never).submitLabel(.search)
                        .onSubmit { Task { await search() } }
                        .onChange(of: text) { old, t in if t.count > old.count + 3, library.add(link: t) { text = "" } }
                    if searching { ProgressView() }
                }.padding(.horizontal, 14).frame(height: 48).background(Color.raised, in: RoundedRectangle(cornerRadius: 14, style: .continuous)).padding(20)
                if library.offline, library.saved.adding.contains(where: { !library.finished($0) }) { Text("No internet. These save by themselves when you are back online.").foregroundStyle(Color.soft).padding(.horizontal, 20).padding(.bottom, 8) }
                if let r = library.resting, r > Date() { Text("YouTube asked for a pause. The rest continues by itself.").foregroundStyle(Color.soft).padding(.horizontal, 20).padding(.bottom, 8) }
                if let list = library.offered {
                    card("That song is in a playlist.", "Save the whole playlist") { library.add(list: list) }
                }
                if asked, !tipDone {
                    card("Tired of the paste question? In Settings, open Paste from Other Apps and choose Allow. It never asks again.", "Open Settings", close: { tipDone = true }) {
                        tipDone = true
                        if let u = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(u) }
                    }
                }
                if let note { Text(note).foregroundStyle(Color.soft).padding(.horizontal, 20) }
                if !found.isEmpty { Heading("Results"); ForEach(found) { ItemRow(item: $0, saves: true) { player.open = true; dismiss() } } }
                ForEach(library.saved.adding) { AddingRow(adding: $0) { go($0, $1) } }
                let now = Set(library.saved.adding.map(\.id)), past = (library.saved.history ?? []).filter { !now.contains($0.id) }
                if !past.isEmpty { Heading("History"); LazyVStack(spacing: 0) { ForEach(past) { PastRow(past: $0) { go($0, $1) } } } }
            }.padding(.bottom, 24)
        }
        .font(.keeps(16)).foregroundStyle(Color.ink).background { Ground() }.presentationDetents([.medium, .large]).presentationBackground(Color.ground)
        .task {
            if let l = await library.copiedLink() { library.add(link: l) }
            else if library.saved.adding.isEmpty, library.tracks.isEmpty { note = "Copy a link to a song or a playlist from YouTube or Spotify, or a song from SoundCloud. It is saved as soon as you open this." }
        }
    }

    private func card(_ words: String, _ button: String, close: (() -> Void)? = nil, act: @escaping () -> Void) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top) {
                Text(words).font(.keeps(15)).fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
                if let close { Button(action: close) { Glyph("x", 14).foregroundStyle(Color.soft).frame(width: 32, height: 32).contentShape(Rectangle()) }.accessibilityLabel("Dismiss") }
            }
            Button(button, action: act).buttonStyle(Pill(strong: true))
        }.padding(16).background(Color.raised, in: RoundedRectangle(cornerRadius: 16, style: .continuous)).padding(.horizontal, 20).padding(.bottom, 12)
    }

    /// A list opens as a page. A song plays, in the big player.
    private func go(_ list: UUID?, _ songs: [String]) {
        if let list, library.playlist(list) != nil { show(list); return }
        guard let id = songs.first(where: { library.track($0) != nil }) else { return }
        player.play(songs.count > 1 ? library.songs(songs).map(\.id) : library.around(id, library.newest), from: id); player.open = true; dismiss()
    }

    private func search() async {
        let q = text.trimmingCharacters(in: .whitespaces)
        guard !q.isEmpty else { return }
        if library.add(link: q) { text = ""; return }
        searching = true; note = nil; defer { searching = false }
        do {
            found = try await YouTubeClient.shared.search(q)
            if found.isEmpty { note = "Nothing found. Try the artist and the title." }
        } catch { note = error.localizedDescription }
    }
}

/// One song or list saved earlier.
struct PastRow: View {
    @Environment(Library.self) private var library
    let past: Past
    let open: (UUID?, [String]) -> Void
    var body: some View {
        HStack(spacing: 13) {
            Button { open(past.playlist, past.songs) } label: { HStack(spacing: 13) {
            Group { if past.list, let art = past.playlist.flatMap({ library.playlist($0)?.art }) { ArtCover(art: art, radius: 8, side: 60) } else { Cover(id: past.songs.first, radius: 8) } }.frame(width: 60, height: 60).overlay { if !past.list { PlayMark() } }
            VStack(alignment: .leading, spacing: 4) {
                Text(past.title).font(.keeps(16, .medium)).lineLimit(1)
                Text((past.list ? past.songs.count.songs + ", " : "") + Date(timeIntervalSince1970: past.added).formatted(.relative(presentation: .named))).font(.keeps(14)).foregroundStyle(Color.soft)
            }
            Spacer(minLength: 0)
            if past.list { Glyph("right", 13).foregroundStyle(Color.soft) }
            }.contentShape(Rectangle()) }.buttonStyle(.plain).accessibilityLabel((past.list ? "Open " : "Play ") + past.title)
            EraseButton(past: past)
        }.padding(.leading, 20).padding(.trailing, 10).padding(.vertical, 8).accessibilityElement(children: .contain).accessibilityIdentifier("past")
    }
}

/// Says that a tap on the cover plays.
struct PlayMark: View {
    var body: some View { Glyph("play", 11, fill: true).foregroundStyle(.white).frame(width: 28, height: 28).background(.black.opacity(0.55), in: Circle()).accessibilityHidden(true) }
}

/// Deletes everything one link brought, after asking.
struct EraseButton: View {
    @Environment(Library.self) private var library
    let past: Past
    @State private var asking = false
    var body: some View {
        let rest = past.songs.filter { !library.isLiked($0) }, what = past.songs.count == 1 ? "song" : past.songs.count.songs
        Button { asking = true } label: { Icon(name: "bin", size: 18) }.accessibilityLabel("Delete \(past.title)")
            .confirmationDialog("Delete \(past.title) from your library?", isPresented: $asking, titleVisibility: .visible) {
                Button("Delete \(what)", role: .destructive) { library.delete(past.songs, with: past.playlist) }
                if !rest.isEmpty, rest.count < past.songs.count { Button("Delete \(rest.count), keep favorites", role: .destructive) { library.delete(rest, with: past.playlist) } }
            }
    }
}

struct AddingRow: View {
    @Environment(Library.self) private var library
    let adding: Adding
    var open: ((UUID?, [String]) -> Void)?
    @State private var all = false
    var body: some View {
        let done = library.finished(adding), list = adding.playlist.flatMap { library.playlist($0) }, brought = library.brought(adding)
        let total = brought?.count ?? 0, left = library.left(adding)
        let progress: Double? = adding.next.map { Double(library.finding[adding.id]?.done ?? $0) / Double(max(1, adding.of ?? 1)) } ?? (brought == nil && adding.trackId == nil ? library.finding[adding.id].map { Double($0.done) / Double(max(1, $0.of)) } : brought == nil ? adding.trackId.flatMap { library.arriving[$0] } : Double(total - left) / Double(max(1, total)))
        let single = adding.single
        let words = adding.problem ?? (single ? songWords(done, progress) : listWords(brought, total, left)), lost = adding.missing ?? []
        let songs = brought ?? adding.trackId.map { [$0] } ?? []
        HStack(spacing: 13) {
            HStack(spacing: 13) {
            Group { if let art = list?.art ?? (adding.list == Library.liked ? .favorites : nil) { ArtCover(art: art, radius: 8, side: 60) } else if let t = adding.trackId { Cover(id: t, radius: 8) } else { WebCover(url: adding.videoId.map { "https://i.ytimg.com/vi/\($0)/mqdefault.jpg" }) } }.frame(width: 60, height: 60).overlay { if done, single, open != nil { PlayMark() } }
            VStack(alignment: .leading, spacing: 4) {
                Text(adding.title ?? (single ? "Copied link" : "Copied playlist")).font(.keeps(16, .medium)).lineLimit(2)
                Text(words).font(.keeps(14)).foregroundStyle(Color.soft)
                if !lost.isEmpty, done {
                    Text("Not on YouTube: " + lost.prefix(all ? lost.count : 3).joined(separator: "; ")).font(.keeps(14)).foregroundStyle(Color.soft)
                    if lost.count > 3 { Button(all ? "Show less" : "Show all \(lost.count)") { all.toggle() }.font(.keeps(14, .medium)).frame(minHeight: 32) }
                }
                if !done, adding.problem == nil { ProgressView(value: min(1, max(0, progress ?? 0))).tint(Color.accent) }
            }
            Spacer(minLength: 0)
            if !single, !songs.isEmpty, open != nil { Glyph("right", 13).foregroundStyle(Color.soft) }
            }.contentShape(Rectangle()).onTapGesture { if !songs.isEmpty { open?(adding.playlist, songs) } }
                .accessibilityAction(named: single ? "Play" : "Open") { if !songs.isEmpty { open?(adding.playlist, songs) } }
            if done, let p = library.past(adding.id) { EraseButton(past: p) }
            if done, let t = adding.trackId { HeartButton(song: t).frame(width: 46, height: 46) }
            else if adding.problem != nil { Button { library.retry(adding.id) } label: { Icon(name: "refresh", size: 18) }.accessibilityLabel("Try again") }
            if !done { Button { library.cancel(adding.id) } label: { Icon(name: "x", size: 17) }.accessibilityLabel("Cancel") }
        }
        .buttonStyle(.borderless)   // in a Form, a tap anywhere on the row would press all of them
        .padding(.leading, 20).padding(.trailing, 10).padding(.vertical, 8).accessibilityElement(children: .contain).accessibilityIdentifier("adding")
    }

    private func songWords(_ done: Bool, _ progress: Double?) -> String {
        if done { return "Saved" }
        if adding.trackId == nil { return "Getting the name and cover" }
        guard let progress else { return "Waiting its turn" }
        return progress > 0 ? "Saving, \(Int(progress * 100))%" : "Starting"
    }

    private func listWords(_ songs: [String]?, _ total: Int, _ left: Int) -> String {
        if let n = adding.next, let of = adding.of, library.finding[adding.id] == nil { return n == 0 ? "\(of.songs), waiting its turn" : "\(n) of \(of) found, waiting" }
        if let n = adding.next, let of = adding.of { return "Finding the songs on YouTube, \(library.finding[adding.id]?.done ?? n) of \(of). Leave the app open" }
        guard let songs else { return library.finding[adding.id].map { "Finding the songs on YouTube, \($0.done) of \($0.of)" } ?? "Reading the playlist" }
        if left > 0 { return "\(total - left) of \(total.songs) saved" }
        // Liked songs may have been in the library already, so they are counted from the file.
        let count = (adding.list == Library.liked ? adding.of.map { $0 - (adding.missing?.count ?? 0) } ?? total : total).songs
        if adding.later == true { return "Saved, \(count). Each one downloads when you play it" }
        let lost = songs.filter { !library.isHere($0) }.count
        if adding.cut == true {
            let more = "A link shows only the first \(Spotify.most) songs. To bring them all, see Profile, Move from Spotify."
            return "Saved, \(count). " + more
        }
        if lost > 0 { return library.limitGB > 0 ? "Saved, \(count). \(lost) not downloaded because of your space limit" : "Saved, but \(lost.songs) could not be downloaded" }
        return "Saved, \(count)"
    }
}
