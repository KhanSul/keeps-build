import SwiftUI

/// What was listened to and when: Keeps' own notes, and the histories from Spotify.
@MainActor @Observable
final class Listening {
    static let shared = Listening()
    private(set) var years: [Int: Year] = [:]
    /// Everything ever heard here, on Spotify or YouTube Music, by the names the weekly mix uses.
    @ObservationIgnored private(set) var known: Set<String> = []
    /// When the files were last written, so an unchanged history is not worked out again.
    @ObservationIgnored private var stamp: [Date?] = []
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

    /// Adds histories from Spotify and YouTube. The same file twice changes nothing.
    func keep(_ d: SpotifyData) async {
        await Task.detached {
            for (name, new) in [("year", d.year), ("all", d.all), ("tube", d.tube)] where !new.isEmpty {
                let old = Self.stored(name), have = Set(old)
                if let o = try? JSONEncoder().encode(old + new.filter { !have.contains($0) }) { try? o.write(to: Files.heard(name), options: .atomic) }
            }
        }.value
        await load()
    }

    func load() async {
        let now = ["keeps", "year", "all", "tube"].map { (try? FileManager.default.attributesOfItem(atPath: Files.heard($0).path))?[.modificationDate] as? Date }
        guard now != stamp else { return }
        stamp = now
        (years, known) = await Task.detached(priority: .userInitiated) {
            let own = ((try? Data(contentsOf: Files.heard("keeps"))) ?? Data()).split(separator: 10).compactMap { try? JSONDecoder().decode(Listen.self, from: Data($0)) }
            let all = Year.join(Self.stored("year"), Self.stored("all")) + Self.stored("tube") + own
            let which = Set(all.map { Calendar.current.component(.year, from: Date(timeIntervalSince1970: $0.at)) })
            // A long history repeats the same songs, so each is worked out once.
            let songs = Dictionary(all.map { ($0.t + "\u{1}" + $0.a, $0) }, uniquingKeysWith: { a, _ in a }).values
            return (Dictionary(uniqueKeysWithValues: which.map { ($0, Year($0, all)) }), Set(songs.map { Mixer.name($0.t, $0.a) }))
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
    @State private var example: Year?
    /// The month whose songs are being looked up.
    @State private var finding: Int?
    @State private var search: Task<Void, Never>?
    /// The month whose songs play.
    @State private var sounding: Int?
    private static let moods = ["dream", "energy", "night", "evening", "calm", "dream", "energy"]
    static func art(_ year: Int, _ n: Int) -> Art { Art.make(seed: UInt32(year * 10 + n), mood: moods[n]) }

    var body: some View {
        let years = Listening.shared.years.filter { !$0.value.songs.isEmpty }
        let real: Year? = (chosen ?? first).flatMap { years[$0] } ?? years.keys.max().flatMap { years[$0] }
        let y = example ?? real
        let which = y.map { "\($0.year) \($0.made)" } ?? ""
        GeometryReader { screen in
            ZStack(alignment: .top) {
                Color.black.ignoresSafeArea()
                // Behind the pages, not in them, so it reaches the edges of the screen.
                if let y {
                    ForEach(0..<7, id: \.self) { n in ArtFill(art: Self.art(y.year, n)).opacity(page == n ? 1 : 0) }
                        .ignoresSafeArea().animation(.easeInOut(duration: 0.35), value: page).accessibilityHidden(true)
                }
                if let y { pages(y, screen.safeAreaInsets).id(which) } else if loaded { nothing } else { ProgressView().tint(.white).frame(maxHeight: .infinity) }
                header(y, years.keys.sorted(by: >))
            }
        }
        .foregroundStyle(.white).font(.keeps(17)).environment(\.colorScheme, .dark)
        .task {
            await Listening.shared.load(); loaded = true
            owned = Dictionary(library.tracks.map { (Year.key($0.title, $0.artist), $0.id) }, uniquingKeysWith: { a, _ in a })
        }
        .task(id: which) {
            // A search begun on another year must not start playing here.
            search?.cancel(); finding = nil; sounding = nil; card = nil
            guard let y, !y.made else { return }
            let drawn = await picture(y)
            if !Task.isCancelled { card = drawn }
        }
        // Nothing should start playing after the story is closed.
        .onDisappear { search?.cancel() }
    }

    private func header(_ y: Year?, _ years: [Int]) -> some View {
        VStack(spacing: 0) {
            HStack(spacing: 6) {
                if let y {
                    Menu {
                        ForEach(years, id: \.self) { n in Button(String(n)) { chosen = n; example = nil; page = 0 } }
                        if owned.count >= 5 { Button("Example") { showExample() } }
                    } label: {
                        HStack(spacing: 6) { Text(y.made ? "Example" : String(y.year)).font(.keeps(17, .medium)); Glyph("down", 12) }.frame(height: 44).contentShape(Rectangle())
                    }.accessibilityLabel("Choose a year")
                }
                Spacer()
                Button { dismiss() } label: { Icon(name: "x") }.accessibilityLabel("Close your year")
            }.padding(.horizontal, 16)
            if y?.made == true { Text("Example, not your listening").font(.keeps(13, .medium)).frame(height: 20) }
            // Messages from the app are drawn under this cover, so they are repeated here.
            if let t = library.toast {
                Text(t).font(.keeps(15, .medium)).multilineTextAlignment(.center).foregroundStyle(.black)
                    .padding(.horizontal, 18).padding(.vertical, 12).background(.white, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
                    .padding(.top, 8).padding(.horizontal, 20).allowsHitTesting(false)
            }
        }
    }

    private func showExample() {
        let now = Calendar.current.component(.year, from: .now)
        example = Year.example(library.tracks.map { (title: $0.title, artist: $0.artist) }, now)
        page = 0
    }

    private var nothing: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Nothing here yet").font(.keeps(34, .bold))
            Text("Keeps writes down what you listen to from now on. For the time before, move your data over from Spotify in Profile.").foregroundStyle(.white.opacity(0.75))
            if owned.count >= 5 { Button { showExample() } label: { wide("See an example", true) }.buttonStyle(.plain).padding(.top, 16) }
        }.padding(28).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
    }

    private func pages(_ y: Year, _ safe: EdgeInsets) -> some View {
        let songs = Array(y.songs.prefix(5)), artists = Array(y.artists.prefix(5)), best = y.months.firstIndex(of: y.months.max() ?? 0) ?? 0
        return TabView(selection: $page) {
            slide(y, 0) {
                Text("Your \(String(y.year))\(y.soFar ? " so far" : "")").font(.keeps(24, .medium))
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
                Text("You listened most in \(Calendar.current.standaloneMonthSymbols[best])").font(.keeps(34, .bold))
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
            memories(y, safe)
            slide(y, 6) {
                YearCardText(year: y)
                if !y.made {
                    VStack(spacing: 10) {
                        if let card { ShareLink(item: Image(uiImage: card), preview: SharePreview(y.cardTitle, image: Image(uiImage: card))) { wide("Share", true) } }
                        Button { save(y) } label: { wide("Save my top songs as a playlist", false) }
                    }.buttonStyle(.plain).padding(.top, 28)
                }
            }
        }
        .tabViewStyle(.page(indexDisplayMode: .always)).ignoresSafeArea()
    }

    /// Every month's songs, to leaf through: a song played a lot brings that time back.
    private func memories(_ y: Year, _ safe: EdgeInsets) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("Month by month").font(.keeps(34, .bold))
            Text("The songs that take you back.").font(.keeps(17))
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 36) {
                    ForEach((0..<12).filter { !y.top[$0].isEmpty }, id: \.self) { m in month(m, y.top[m]) }
                }.padding(.vertical, 16)
            }.scrollIndicators(.hidden)
        }
        // The frame is inset, not the content, so nothing scrolls under the menu or the page dots.
        .padding(.horizontal, 28).padding(.top, safe.top + (y.made ? 72 : 52)).padding(.bottom, safe.bottom + 48)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        .tag(5)
    }

    private func month(_ m: Int, _ top: [Year.Top]) -> some View {
        let name = Calendar.current.standaloneMonthSymbols[m]
        let on = sounding == m && Player.shared.playing
        return VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(name).font(.keeps(30, .bold)).accessibilityAddTraits(.isHeader)
                Spacer(minLength: 0)
                Button { if sounding == m, Player.shared.current != nil { Player.shared.toggle() } else { play(m, top) } } label: {
                    ZStack { if finding == m { ProgressView().tint(.black) } else { Glyph(on ? "pause" : "play", 18, fill: true).foregroundStyle(.black) } }
                        .frame(width: 46, height: 46).background(.white, in: Circle())
                }.buttonStyle(.plain).accessibilityLabel(on ? "Pause" : "Play \(name)")
            }
            if let s = top.first {
                TopPicture(top: s, track: owned[s.id]).frame(width: 220, height: 220).padding(.vertical, 10)
                Text(s.title).font(.keeps(24, .bold)).lineLimit(2)
                Text("\(s.artist), \(times(s.plays))").font(.keeps(15)).foregroundStyle(.white.opacity(0.8)).lineLimit(1).padding(.bottom, 8)
            }
            ForEach(Array(top.enumerated().dropFirst()), id: \.element.id) { row($0.offset + 1, $0.element, "\($0.element.artist), \(times($0.element.plays))", side: 46) }
        }
    }

    private func play(_ m: Int, _ top: [Year.Top]) {
        guard finding != m else { return }
        search?.cancel(); finding = m
        search = Task {
            // Library songs by their id; a gap stands for each one found on YouTube, so the order stays.
            var ids: [String?] = [], found: [Item] = []
            for s in top {
                if let id = owned[s.id], library.track(id) != nil { ids.append(id); continue }
                let hit = try? await YouTubeClient.shared.match(Item(query: "\(s.artist) \(s.title)", title: s.title, artist: s.artist))
                if Task.isCancelled { return }
                // The same video twice would be dropped by visit and shift the rest.
                if let hit, let v = hit.videoId, !found.contains(where: { $0.videoId == v }) { ids.append(nil); found.append(hit) }
            }
            var visited = found.isEmpty ? [] : library.visit(found)
            let all = ids.compactMap { $0 ?? (visited.isEmpty ? nil : visited.removeFirst()) }
            finding = nil
            if let start = all.first { Player.shared.play(all, from: start); sounding = m } else { library.say("None of these songs could be played") }
        }
    }

    private func slide(_ y: Year, _ n: Int, @ViewBuilder _ content: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 4, content: content).padding(.horizontal, 28).padding(.vertical, 70)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
            .tag(n)
    }

    private func row(_ n: Int, _ t: Year.Top, _ words: String, round: Bool = false, side: CGFloat = 64) -> some View {
        HStack(spacing: 14) {
            Text("\(n)").font(.keeps(22, .bold)).frame(width: 22)
            TopPicture(top: t, track: round ? nil : owned[t.id], artist: round).frame(width: side, height: side)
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
        guard let back = await Gallery.shared.draw(Self.art(y.year, 6), 600) else { return nil }
        let r = ImageRenderer(content: YearCardText(year: y).padding(28).frame(width: 360, height: 640, alignment: .leading).foregroundStyle(.white)
            .background { Image(uiImage: back).resizable().scaledToFill().overlay { Color.black.opacity(0.42) } }.clipped())
        r.scale = 3; return r.uiImage
    }
}

private extension Year {
    /// Until December the current year is not over. An example has all twelve months.
    var soFar: Bool {
        let now = Calendar.current.dateComponents([.year, .month], from: .now)
        return !made && now.year == year && now.month != 12
    }
    var cardTitle: String { "My \(String(year)) in music\(soFar ? " so far" : "")" }
}

struct YearCardText: View {
    let year: Year
    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(year.cardTitle).font(.keeps(30, .bold))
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
