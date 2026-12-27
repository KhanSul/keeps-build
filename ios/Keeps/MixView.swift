import SwiftUI

/// Makes the weekly mix and keeps it until the next Monday.
@MainActor @Observable
final class Weekly {
    static let shared = Weekly()
    private(set) var mix = (try? Data(contentsOf: Files.base.appending(path: "mix.json"))).flatMap { try? JSONDecoder().decode(Mix.self, from: $0) }
    private(set) var busy = false
    private(set) var problem: String?
    /// The taste changed while a mix was being made.
    @ObservationIgnored private var once = false

    /// Something to go by: a few songs, or tastes.
    var possible: Bool { let l = Library.shared; return l.tracks.count > 2 || l.saved.genres?.isEmpty == false || l.saved.artists?.isEmpty == false }

    /// Its own task, so leaving the page does not stop it.
    func refresh(again: Bool = false) {
        Task {
            if busy { once = once || again; return }
            await make(again)
            while once { once = false; await make(true) }
        }
    }

    private func make(_ again: Bool) async {
        let week = Mixer.week(.now), old = mix
        guard possible, !Library.shared.asks, again || old?.week != week || old?.items.isEmpty == true else { return }
        busy = true; problem = nil; defer { busy = false }
        let l = Library.shared, yt = YouTubeClient.shared
        await Listening.shared.load()
        var radios: [Mixer.Radio] = [], trouble: Error?
        for (weight, t) in seeds() {
            guard let v = t.videoId else { continue }
            do { radios.append(.init(weight: weight, items: Array(try await yt.radio(v).dropFirst()))) } catch { trouble = error; if (error as? Trouble)?.offline == true { break } }
        }
        // Chosen tastes fill in where the library is still small, and always have a say.
        for a in (l.saved.artists ?? []).shuffled().prefix(radios.count < 4 ? 5 : 2) {
            do { if let v = try await yt.artist(a).songs.first?.videoId { radios.append(.init(weight: 1.5, items: try await yt.radio(v))) } } catch { trouble = error }
        }
        for g in (l.saved.genres ?? []).shuffled().prefix(radios.count < 4 ? 4 : 2) {
            do { radios.append(.init(weight: 1.2, items: try await yt.genre(g).shuffled())) } catch { trouble = error }
        }
        var known = Listening.shared.known
        for t in l.tracks + (l.saved.guests ?? []).filter({ l.saved.plays[$0.id, default: 0] > 0 }) { known.insert(Mixer.name(t.title, t.artist)) }
        let own = Set(l.tracks.map { Artists.key(Artists.first($0.artist)) })
        var past = old?.past ?? []
        if let old, old.week != week || again { past.insert(old.items.map { Mixer.name($0.title, $0.artist) }, at: 0) }
        past = Array(past.prefix(5))
        let items = Mixer.pick(radios, known: known, past: Set(past.joined()), heard: own)
        // Too few would be a poor week. The old mix stays, and the next visit tries again.
        guard items.count >= 5 else { problem = trouble?.localizedDescription ?? "Save or play a few more songs, and the mix has something to go by."; return }
        let new = Mix(week: week, items: items, past: past); mix = new
        if let d = try? JSONEncoder().encode(new) { try? d.write(to: Files.base.appending(path: "mix.json"), options: .atomic) }
    }

    /// Eight songs by eight artists: the loved, the often played and the recent, with some chance so weeks differ.
    private func seeds() -> [(Double, Track)] {
        let l = Library.shared, now = Date().timeIntervalSince1970
        let all = l.tracks.filter { $0.videoId != nil }.map { t -> (Double, Track) in
            var s = l.isLiked(t.id) ? 3.0 : 1
            s += min(4, Double(l.saved.plays[t.id, default: 0]) / 2)
            if now - (l.saved.lastPlayed[t.id] ?? 0) < 28 * 86400 { s += 2 }
            if now - t.added < 28 * 86400 { s += 1 }
            return (s, t)
        }
        var by = Set<String>()
        let drawn: [(luck: Double, points: Double, track: Track)] = all.map { ($0.0 * Double.random(in: 0.5...1.5), $0.0, $0.1) }
        let one = drawn.sorted { $0.luck > $1.luck }.filter { by.insert(Artists.key(Artists.first($0.track.artist))).inserted }
        return one.prefix(8).map { (1 + $0.points / 5, $0.track) }
    }
}

/// The way to the mix on Home.
struct MixCard: View {
    @Environment(Library.self) private var library
    private let weekly = Weekly.shared
    var body: some View {
        if weekly.possible {
            NavigationLink(value: Spot.mix) {
                HStack(spacing: 14) {
                    ArtCover(art: Self.art, radius: 14, side: 74).frame(width: 74)
                    VStack(alignment: .leading, spacing: 3) {
                        Text("New for you").font(.keeps(19, .bold))
                        Text(weekly.mix.map { "\($0.items.count.songs) you have not heard, new every Monday" } ?? (weekly.busy ? "Looking for songs you have not heard" : "Songs you have not heard, new every Monday")).font(.keeps(14)).foregroundStyle(Color.soft).multilineTextAlignment(.leading)
                    }
                    Spacer(minLength: 0)
                    if weekly.busy { ProgressView() } else { Glyph("right", 13).foregroundStyle(Color.soft) }
                }.padding(12).background(Color.raised, in: RoundedRectangle(cornerRadius: 20, style: .continuous)).contentShape(Rectangle())
            }.buttonStyle(.plain).padding(.horizontal, 14).padding(.top, 22)
                .task(id: "\(library.tracks.count > 2) \(library.asks)") { weekly.refresh() }
        }
    }
    static let art = Art(seed: 7, mood: "dream", shape: .aurora, colors: ["#2BD9A8", "#2A6BF2", "#7A2BE0"], dark: 0.1, glow: 0.7, flow: 0.8)
}

struct MixView: View {
    @Environment(Library.self) private var library
    @Environment(Player.self) private var player
    @State private var asking = false
    private let weekly = Weekly.shared

    var body: some View {
        let items = weekly.mix?.items ?? []
        Page("New for you") {
            Text("Songs you have not heard, chosen from what you listen to. A new mix comes every Monday. Save the ones you like, the rest make room.").foregroundStyle(Color.soft).padding(.horizontal, 20)
            HStack(spacing: 8) {
                Button("Play") { start(items, false) }.buttonStyle(Pill(strong: true))
                Button("Shuffle") { start(items, true) }.buttonStyle(Pill())
                Button("Save as playlist") { save(items) }.buttonStyle(Pill())
            }.padding(.horizontal, 20).padding(.vertical, 16).disabled(items.isEmpty)
            if weekly.busy { HStack(spacing: 10) { ProgressView(); Text("Looking for songs. This takes about half a minute.") }.foregroundStyle(Color.soft).padding(.horizontal, 20).padding(.bottom, 10) }
            if let p = weekly.problem { Text(p).foregroundStyle(Color.soft).padding(.horizontal, 20).padding(.bottom, 10) }
            LazyVStack(spacing: 0) { ForEach(items) { ItemRow(item: $0, among: items) } }
            VStack(alignment: .leading, spacing: 10) {
                Button("Change your taste") { asking = true }.buttonStyle(Pill())
                Button("Make a new mix now") { weekly.refresh(again: true) }.buttonStyle(Pill()).disabled(weekly.busy)
            }.padding(20)
        }
        .task { weekly.refresh() }
        .sheet(isPresented: $asking) { TastesView() }
    }

    private func start(_ items: [Item], _ shuffle: Bool) { player.play(library.visit(items), shuffle: shuffle) }
    private func save(_ items: [Item]) { library.newPlaylist("New for you, \(Date().formatted(.dateTime.day().month(.wide)))", with: library.visit(items)) }
}
