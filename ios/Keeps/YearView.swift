import SwiftUI

/// What was listened to and when: Keeps' own notes, and the histories from Spotify.
@MainActor @Observable
final class Listening {
    static let shared = Listening()
    private(set) var years: [Int: Year] = [:]
    @ObservationIgnored private let writer = DispatchQueue(label: "app.keeps.heard")

    /// One line per listen, added at the end, so a long history never has to be written again.
    func add(_ l: Listen) {
        writer.async {
            guard var d = try? JSONEncoder().encode(l) else { return }
            d.append(10)
            let u = Files.heard("keeps")
            if let h = try? FileHandle(forWritingTo: u) { defer { try? h.close() }; _ = try? h.seekToEnd(); try? h.write(contentsOf: d) } else { try? d.write(to: u) }
        }
    }

    private nonisolated static func stored(_ name: String) -> [Listen] {
        (try? Data(contentsOf: Files.heard(name))).flatMap { try? JSONDecoder().decode([Listen].self, from: $0) } ?? []
    }

    /// Adds Spotify's histories. The same file twice changes nothing.
    func keep(_ d: SpotifyData) async {
        await Task.detached {
            for (name, new) in [("year", d.year), ("all", d.all)] where !new.isEmpty {
                let old = Self.stored(name), have = Set(old)
                if let o = try? JSONEncoder().encode(old + new.filter { !have.contains($0) }) { try? o.write(to: Files.heard(name), options: .atomic) }
            }
        }.value
        await load()
    }

    func load() async {
        years = await Task.detached(priority: .userInitiated) {
            let own = ((try? Data(contentsOf: Files.heard("keeps"))) ?? Data()).split(separator: 10).compactMap { try? JSONDecoder().decode(Listen.self, from: Data($0)) }
            let all = Year.join(Self.stored("year"), Self.stored("all")) + own
            let which = Set(all.map { Calendar.current.component(.year, from: Date(timeIntervalSince1970: $0.at)) })
            return Dictionary(uniqueKeysWithValues: which.map { ($0, Year($0, all)) })
        }.value
    }

    /// The year to look back on in December and January, once there is something to show.
    var season: Year? {
        let now = Calendar.current.dateComponents([.year, .month], from: .now)
        guard let y = now.year, let m = now.month, m == 12 || m == 1, let it = years[m == 12 ? y : y - 1], it.songs.count >= 5 else { return nil }
        return it
    }
}

/// On Home at the turn of the year.
struct YearCard: View {
    let year: Year
    @State private var open = false
    var body: some View {
        Button { open = true } label: {
            HStack(spacing: 16) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Your \(String(year.year))").font(.keeps(24, .bold))
                    Text("\(year.minutes.formatted()) minutes of music").font(.keeps(15))
                }
                Spacer(minLength: 0)
                Glyph("play", 20, fill: true).foregroundStyle(.black).frame(width: 50, height: 50).background(.white, in: Circle())
            }
            .foregroundStyle(.white).padding(20).frame(maxWidth: .infinity)
            .background { ArtFill(art: YearView.art(year.year, 0)) }.clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
        }.buttonStyle(.plain).padding(.horizontal, 20).padding(.top, 26)
            .fullScreenCover(isPresented: $open) { YearView(first: year.year) }
    }
}

/// A drawn picture that fills any shape, darkened so white text reads on it.
struct ArtFill: View {
    let art: Art
    var body: some View {
        GeometryReader { g in
            let side = max(g.size.width, g.size.height)
            ArtCover(art: art, radius: 0, side: 400).frame(width: side, height: side).position(x: g.size.width / 2, y: g.size.height / 2)
        }.overlay { Color.black.opacity(0.42) }.clipped()
    }
}

struct YearView: View {
    @Environment(Library.self) private var library
    @Environment(\.dismiss) private var dismiss
    /// The year to open with. Without one, the newest.
    var first: Int?
    @State private var chosen: Int?
    @State private var page = 0
    @State private var loaded = false
    @State private var card: UIImage?
    @State private var owned: [String: String] = [:]
    private static let moods = ["dream", "energy", "night", "evening", "calm", "energy"]
    static func art(_ year: Int, _ n: Int) -> Art { Art.make(seed: UInt32(year * 10 + n), mood: moods[n]) }

    var body: some View {
        let years = Listening.shared.years.filter { !$0.value.songs.isEmpty }
        let y = (chosen ?? first).flatMap { years[$0] } ?? years.keys.max().flatMap { years[$0] }
        ZStack(alignment: .top) {
            Color.black.ignoresSafeArea()
            if let y { pages(y) } else if loaded { nothing } else { ProgressView().tint(.white).frame(maxHeight: .infinity) }
            HStack(spacing: 6) {
                if let y, years.count > 1 {
                    Menu { ForEach(years.keys.sorted(by: >), id: \.self) { n in Button(String(n)) { chosen = n; page = 0 } } } label: {
                        HStack(spacing: 6) { Text(String(y.year)).font(.keeps(17, .medium)); Glyph("down", 12) }.frame(height: 44).contentShape(Rectangle())
                    }.accessibilityLabel("Choose a year")
                }
                Spacer()
                Button { dismiss() } label: { Icon(name: "x") }.accessibilityLabel("Close your year")
            }.padding(.horizontal, 16)
        }
        .foregroundStyle(.white).font(.keeps(17)).environment(\.colorScheme, .dark)
        .task {
            await Listening.shared.load(); loaded = true
            owned = Dictionary(library.tracks.map { (Year.key($0.title, $0.artist), $0.id) }, uniquingKeysWith: { a, _ in a })
        }
        .task(id: y?.year) { card = nil; if let y { card = await picture(y) } }
    }

    private var nothing: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Nothing here yet").font(.keeps(34, .bold))
            Text("Keeps writes down what you listen to from now on. For the time before, move your data over from Spotify in Profile.").foregroundStyle(.white.opacity(0.75))
        }.padding(28).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
    }

    private func pages(_ y: Year) -> some View {
        let songs = Array(y.songs.prefix(5)), artists = Array(y.artists.prefix(5)), best = y.months.firstIndex(of: y.months.max() ?? 0) ?? 0
        return TabView(selection: $page) {
            slide(y, 0) {
                Text("Your \(String(y.year))").font(.keeps(24, .medium))
                Text(y.minutes.formatted()).font(.keeps(84, .bold)).minimumScaleFactor(0.5).lineLimit(1)
                Text("minutes of music").font(.keeps(28, .bold))
                Text("\(y.songs.count.songs) by \(y.artists.count == 1 ? "1 artist" : "\(y.artists.count) artists").").font(.keeps(19)).padding(.top, 14)
            }
            slide(y, 1) {
                if let s = songs.first {
                    Text("Your song of the year").font(.keeps(24, .medium))
                    TopPicture(top: s, track: owned[s.id]).frame(width: 260).padding(.vertical, 18)
                    Text(s.title).font(.keeps(38, .bold)).lineLimit(3).minimumScaleFactor(0.6)
                    Text(s.artist).font(.keeps(20))
                    Text("Played \(times(s.plays))").font(.keeps(19)).padding(.top, 10)
                }
            }
            slide(y, 2) { Text("Your top songs").font(.keeps(34, .bold)).padding(.bottom, 18); ForEach(Array(songs.enumerated()), id: \.element.id) { row($0 + 1, $1, "\($1.artist), \(times($1.plays))") } }
            slide(y, 3) { Text("Your top artists").font(.keeps(34, .bold)).padding(.bottom, 18); ForEach(Array(artists.enumerated()), id: \.element.id) { row($0 + 1, $1, "\(($1.seconds / 60).formatted()) minutes", round: true) } }
            slide(y, 4) {
                Text("\(Calendar.current.standaloneMonthSymbols[best]) was your loudest month").font(.keeps(34, .bold))
                Text("\(y.months[best].formatted()) minutes").font(.keeps(19)).padding(.bottom, 30)
                HStack(alignment: .bottom, spacing: 7) {
                    ForEach(0..<12, id: \.self) { m in
                        VStack(spacing: 8) {
                            RoundedRectangle(cornerRadius: 5, style: .continuous).fill(.white.opacity(m == best ? 1 : 0.38)).frame(height: max(4, 220 * Double(y.months[m]) / Double(max(1, y.months[best]))))
                            Text(Calendar.current.veryShortStandaloneMonthSymbols[m]).font(.keeps(13))
                        }.frame(maxWidth: .infinity)
                    }
                }.accessibilityHidden(true)
            }
            slide(y, 5) {
                YearCardText(year: y)
                VStack(spacing: 10) {
                    if let card { ShareLink(item: Image(uiImage: card), preview: SharePreview("My \(String(y.year)) in music", image: Image(uiImage: card))) { wide("Share", true) } }
                    Button { save(y) } label: { wide("Save my top songs as a playlist", false) }
                }.buttonStyle(.plain).padding(.top, 28)
            }
        }
        .tabViewStyle(.page(indexDisplayMode: .always)).ignoresSafeArea().id(y.year)
    }

    private func slide(_ y: Year, _ n: Int, @ViewBuilder _ content: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 4, content: content).padding(.horizontal, 28).padding(.vertical, 70)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
            .background { ArtFill(art: Self.art(y.year, n)) }.tag(n)
    }

    private func row(_ n: Int, _ t: Year.Top, _ words: String, round: Bool = false) -> some View {
        HStack(spacing: 14) {
            Text("\(n)").font(.keeps(22, .bold)).frame(width: 22)
            TopPicture(top: t, track: round ? nil : owned[t.id], artist: round).frame(width: 64)
            VStack(alignment: .leading, spacing: 3) { Text(t.title).font(.keeps(19, .bold)); Text(words).font(.keeps(15)).foregroundStyle(.white.opacity(0.8)) }.lineLimit(1)
            Spacer(minLength: 0)
        }.padding(.vertical, 7).accessibilityElement(children: .combine)
    }

    private func times(_ n: Int) -> String { n == 1 ? "once" : "\(n.formatted()) times" }

    private func wide(_ words: String, _ strong: Bool) -> some View {
        Text(words).font(.keeps(17, .medium)).foregroundStyle(strong ? .black : .white).frame(maxWidth: .infinity, minHeight: 50)
            .background(strong ? AnyShapeStyle(.white) : AnyShapeStyle(.white.opacity(0.2)), in: Capsule()).contentShape(Capsule())
    }

    private func save(_ y: Year) {
        library.move("Top songs \(y.year)", y.songs.prefix(50).map { Item(query: "\($0.artist) \($0.title)", title: $0.title, artist: $0.artist) })
        library.say("Saving \(min(50, y.songs.count).songs) to Library"); dismiss()
    }

    private func picture(_ y: Year) async -> UIImage? {
        guard let back = await Gallery.shared.draw(Self.art(y.year, 5), 600) else { return nil }
        let r = ImageRenderer(content: YearCardText(year: y).padding(28).frame(width: 360, height: 640, alignment: .leading).foregroundStyle(.white)
            .background { Image(uiImage: back).resizable().scaledToFill().overlay { Color.black.opacity(0.42) } }.clipped())
        r.scale = 3; return r.uiImage
    }
}

struct YearCardText: View {
    let year: Year
    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("My \(String(year.year)) in music").font(.keeps(30, .bold))
            Text("\(year.minutes.formatted()) minutes").font(.keeps(19)).padding(.bottom, 20)
            HStack(alignment: .top, spacing: 18) { list("Top songs", year.songs); list("Top artists", year.artists) }
        }
    }
    private func list(_ title: String, _ all: [Year.Top]) -> some View {
        VStack(alignment: .leading, spacing: 9) {
            Text(title).font(.keeps(15)).opacity(0.8)
            ForEach(Array(all.prefix(5).enumerated()), id: \.element.id) { n, t in Text("\(n + 1)  \(t.title)").font(.keeps(16, .bold)).lineLimit(1) }
        }.frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// The cover of a top song, or the picture of a top artist. What is not in the library is looked up.
struct TopPicture: View {
    let top: Year.Top
    let track: String?
    var artist = false
    @State private var url: String?
    var body: some View {
        if let track { Cover(id: track, radius: 12) } else {
            GeometryReader { g in WebCover(url: url, radius: artist ? g.size.width / 2 : 12) }.aspectRatio(1, contentMode: .fit)
                .task(id: top.id) {
                    let yt = YouTubeClient.shared
                    url = artist ? try? await yt.artists(top.title).first?.art : try? await yt.match(Item(query: "\(top.artist) \(top.title)", title: top.title, artist: top.artist))?.art
                }
        }
    }
}
