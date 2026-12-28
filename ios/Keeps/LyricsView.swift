import SwiftUI

extension Lyrics {
    private struct Kept: Codable { var of: String; var at: Double; var lyrics: Lyrics }

    private static let folder: URL = {
        var f = Files.base.appending(path: "Lyrics")
        try? FileManager.default.createDirectory(at: f, withIntermediateDirectories: true,
            attributes: [.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication])
        var v = URLResourceValues(); v.isExcludedFromBackup = true
        try? f.setResourceValues(v)
        return f
    }()

    /// From the phone when it was asked before, so it works without internet. "None" is asked again after a week.
    static func of(_ t: Track) async throws -> Lyrics {
        let file = folder.appending(path: "\(t.id).json"), name = "\(t.title)\n\(t.artist)"
        if let d = try? Data(contentsOf: file), let k = try? JSONDecoder().decode(Kept.self, from: d), k.of == name,
           !k.lyrics.isNone || Date().timeIntervalSince1970 - k.at < 7 * 86400 { return k.lyrics }
        let found = try await find(title: t.title, artist: t.artist, duration: t.duration)
        try? JSONEncoder().encode(Kept(of: name, at: Date().timeIntervalSince1970, lyrics: found)).write(to: file, options: .atomic)
        return found
    }
}

struct LyricsView: View {
    @Environment(Library.self) private var library
    @Environment(Player.self) private var player
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var still
    @State private var found: Lyrics?
    @State private var problem: String?
    /// The song that `found` and `problem` are about.
    @State private var of = ""
    @State private var tries = 0
    @State private var now: Int?
    /// The person is looking around, so the page does not move by itself.
    @State private var held = false
    @State private var rest: UUID?

    private struct Beat: Equatable { var time: Double; var playing: Bool; var lines: [Lyrics.Line] }

    var body: some View {
        let t = player.current.flatMap { library.track($0) }
        let key = t.map { "\($0.id)\n\($0.title)\n\($0.artist)" } ?? ""
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(t?.title ?? "Nothing playing").font(.keeps(19, .bold)).lineLimit(1)
                    Text(t?.artist ?? "").font(.keeps(15)).foregroundStyle(Color.soft).lineLimit(1)
                }.accessibilityElement(children: .combine).accessibilityAddTraits(.isHeader)
                Spacer(minLength: 0)
                Button("Done") { dismiss() }.buttonStyle(Pill())
            }.padding(.horizontal, 24).padding(.top, 18).padding(.bottom, 10)
            Group {
                if t == nil { note("Play a song to see its lyrics") }
                else if of != key { wait }
                else if let problem { VStack(spacing: 16) { note(problem).fixedSize(horizontal: false, vertical: true); Button("Try again") { self.problem = nil; tries += 1 }.buttonStyle(Pill()) } }
                else if let found {
                    if !found.lines.isEmpty { timed(found.lines).id(key) }
                    else if let text = found.plain { ScrollView(showsIndicators: false) { Text(text).font(.keeps(20, .medium)).lineSpacing(7).frame(maxWidth: .infinity, alignment: .leading).padding(24) }.id(key) }
                    else { note(found.instrumental ? "This song is instrumental" : "No lyrics found for this song") }
                } else { wait }
            }.frame(maxWidth: .infinity, maxHeight: .infinity)
            Text("Lyrics from LRCLIB").font(.keeps(13)).foregroundStyle(Color.soft).padding(.vertical, 10)
        }
        .foregroundStyle(Color.ink).background { Backdrop() }
        .task(id: "\(key)\n\(tries)") {
            found = nil; problem = nil; now = nil; held = false; rest = nil; of = ""
            guard let t else { return }
            do {
                let l = try await Lyrics.of(t)
                try Task.checkCancellation()
                found = l; of = key
            } catch {
                if Task.isCancelled || error is CancellationError { return }
                problem = error.localizedDescription; of = key
            }
        }
        // The player tells the time twice a second. A line due before the next telling is waited for here.
        .task(id: Beat(time: player.time, playing: player.playing, lines: of == key ? found?.lines ?? [] : [])) {
            guard of == key, let l = found, !l.lines.isEmpty else { return }
            let time = player.time, at = l.line(at: time)
            now = at
            let next = at.map { $0 + 1 } ?? 0
            guard player.playing, l.lines.indices.contains(next) else { return }
            let wait = l.lines[next].time - Lyrics.lead - time
            guard wait < 0.5 else { return }
            try? await Task.sleep(for: .seconds(max(0, wait)))
            if !Task.isCancelled { now = next }
        }
    }

    private var wait: some View { ProgressView().accessibilityLabel("Loading lyrics") }

    private func note(_ text: String) -> some View {
        Text(text).font(.keeps(17)).foregroundStyle(Color.soft).multilineTextAlignment(.center).padding(.horizontal, 32)
    }

    private func timed(_ lines: [Lyrics.Line]) -> some View {
        ScrollViewReader { page in
            ScrollView(showsIndicators: false) {
                // Not lazy, so that scrolling to a line lands exactly.
                VStack(alignment: .leading, spacing: 4) {
                    ForEach(lines.indices, id: \.self) { i in row(lines[i], i) }
                }.padding(.leading, 24).padding(.trailing, 44).padding(.top, 60).padding(.bottom, 320)
            }
            .onScrollPhaseChange { _, phase in
                if phase == .interacting { held = true; rest = nil }
                else if phase == .idle, held, rest == nil { rest = UUID() }
            }
            .task(id: rest) {
                guard rest != nil else { return }
                try? await Task.sleep(for: .seconds(4))
                if Task.isCancelled { return }
                held = false; rest = nil; follow(page)
            }
            .onChange(of: now) { if !held { follow(page) } }
            .onAppear { page.scrollTo(now ?? 0, anchor: UnitPoint(x: 0.5, y: 0.4)) }
        }
    }

    private func follow(_ page: ScrollViewProxy) {
        withAnimation(still ? nil : .smooth(duration: 0.45)) { page.scrollTo(now ?? 0, anchor: UnitPoint(x: 0.5, y: 0.4)) }
    }

    @ViewBuilder private func row(_ line: Lyrics.Line, _ i: Int) -> some View {
        if line.text.isEmpty { Color.clear.frame(height: 18) }
        else {
            let current = now == i
            Button { held = false; rest = nil; now = i; player.seek(line.time) } label: {
                // One type size for all, so lines do not wrap anew and make the page jump.
                Text(line.text).font(.keeps(24, .bold)).multilineTextAlignment(.leading)
                    .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading).contentShape(Rectangle())
                    .scaleEffect(current ? 1.06 : 1, anchor: .leading).opacity(current ? 1 : 0.38)
                    .animation(still ? nil : .smooth(duration: 0.3), value: current)
            }
            .buttonStyle(.plain)
            .accessibilityAddTraits(current ? .isSelected : [])
        }
    }
}
