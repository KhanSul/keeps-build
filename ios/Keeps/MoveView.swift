import SwiftUI
import UniformTypeIdentifiers

/// Brings everything over from Spotify, from the file Spotify gives people with their own data. Lists and histories from elsewhere come in by the same button.
struct MoveView: View {
    @Environment(Library.self) private var library
    @State private var choosing = false
    @State private var reading = false
    @State private var note: String?
    @State private var data: SpotifyData?
    @State private var lists: Set<String> = []
    @State private var liked = true
    @State private var albums = true
    @State private var download = true
    /// Counts the moves begun here, so the page starts again at the top.
    @State private var moves = 0
    /// When Spotify's page was opened to ask for the file, so that coming back shows where one was.
    @AppStorage("askedSpotify") private var asked = 0.0
    @Environment(\.openURL) private var openURL

    var body: some View {
        Form {
            let going = library.saved.adding.filter { $0.later != nil }
            if !going.isEmpty { Section("Your move") { ForEach(going) { AddingRow(adding: $0).listRowInsets(EdgeInsets()) } } }
            if let data { found(data) } else if moves > 0 { started } else { steps }
        }.id(moves)
        .font(.keeps(17)).foregroundStyle(Color.ink)
        .scrollIndicators(.hidden).rosy().navigationTitle("Bring your Spotify").navigationBarTitleDisplayMode(.inline)
        .fileImporter(isPresented: $choosing, allowedContentTypes: [.zip, .json, .folder, .commaSeparatedText, .tabSeparatedText, .plainText], allowsMultipleSelection: true) { r in
            if case .success(let files) = r { Task { await read(files) } }
        }
        .alert("Nothing to bring", isPresented: Binding(get: { note != nil }, set: { if !$0 { note = nil } })) {} message: { Text(note ?? "") }
    }

    private var started: some View {
        Section {
            Text("Your move has started").font(.keeps(17, .bold))
            Text("Leave the app open until every song is found. You can listen meanwhile. If you close it, it goes on next time.").font(.keeps(15))
            Button("Bring something else") { moves = 0 }
        }
    }

    @ViewBuilder private var steps: some View {
        Section("What comes over") {
            comes(Glyph("heart", 18), "Playlists and liked songs, any number")
            comes(Glyph("layers", 18), "Saved albums")
            comes(Glyph("headphones", 18, fill: true), "Your listening history, for Your year")
        }
        Section {
            step(1, "Ask Spotify for your file", "Sign in, find Download your data and tick Account data. That has your playlists and liked songs. Tick Extended streaming history too if you want all your past years. Then confirm in the email Spotify sends.")
            if asked > 0 { Text("You opened Spotify's page on \(Date(timeIntervalSince1970: asked).formatted(.dateTime.day().month(.wide)))").font(.keeps(15)).foregroundStyle(Color.soft) }
            Button("Open Spotify's page") {
                if asked == 0 { asked = Date().timeIntervalSince1970 }
                openURL(URL(string: "https://www.spotify.com/account/privacy/")!)
            }.buttonStyle(Pill(strong: asked == 0))
        }
        Section { step(2, "Wait for the email", "It takes a few days. Open the email on this iPhone, tap the download button and leave the file zipped. The long history comes later in a second email. You do not have to wait for it.") }
        Section {
            step(3, "Choose the file here", "Tap the button, open Downloads and tap the zip from Spotify. It stays on this iPhone.")
            chooser(strong: asked > 0)
        }
        Section("Only one playlist?") {
            Text("Copy its link in Spotify and open Add. A link brings up to \(Spotify.most) songs.").font(.keeps(15))
        }
        Section("Longer than \(Spotify.most) songs") {
            Text("The surest way is the file above. It has no limit.").font(.keeps(15))
            Text("Faster, with a computer: select the songs in Spotify and copy them. Spotify may take only 100 at a time, so scroll to the end, select again, and compare the number Keeps shows. Send the text to your iPhone, copy it there and tap Add.").font(.keeps(15))
            Text("A CSV file from a playlist exporter works too.").font(.keeps(15))
            chooser()
        }
        Section("Listened somewhere else?") {
            Text("YouTube Music: in Google Takeout, choose only YouTube history and set its format to JSON. Choose the zip Google sends here. Only YouTube Music and artist channels count, not ordinary videos. The file does not say how long each song played, so each counts as 3 minutes.").font(.keeps(15))
            Link("Open Google Takeout", destination: URL(string: "https://takeout.google.com")!)
            chooser()
            Text("SoundCloud gives no file Keeps can read. Links to single songs work in Add.").font(.keeps(15))
        }
    }

    private func comes(_ glyph: Glyph, _ words: String) -> some View {
        HStack(spacing: 14) { glyph; Text(words).font(.keeps(16)) }
    }

    private func step(_ n: Int, _ title: String, _ words: String) -> some View {
        HStack(alignment: .top, spacing: 14) {
            Text("\(n)").font(.keeps(15, .bold))
                .foregroundStyle(Color.ground).frame(width: 30, height: 30).background(Color.accent, in: Circle())
            VStack(alignment: .leading, spacing: 4) { Text(title).font(.keeps(17, .medium)); Text(words).font(.keeps(15)).foregroundStyle(Color.soft) }
        }.padding(.vertical, 4)
    }

    private func chooser(strong: Bool = false) -> some View {
        Button { choose() } label: { HStack(spacing: 8) { Text("Choose the file"); if reading { ProgressView() } }.frame(maxWidth: .infinity) }
            .buttonStyle(Pill(strong: strong)).disabled(reading)
    }

    @ViewBuilder private func found(_ d: SpotifyData) -> some View {
        if !d.liked.isEmpty || !d.albums.isEmpty {
            Section {
                if !d.liked.isEmpty { Toggle(isOn: $liked) { line("Liked songs", d.liked.count.songs + ", to Favorites") }.tint(Color.active) }
                if !d.albums.isEmpty { Toggle(isOn: $albums) { line("Saved albums", d.albums.count == 1 ? "1 album" : "\(d.albums.count) albums") }.tint(Color.active) }
            }
        }
        if !d.lists.isEmpty {
            Section("Playlists") {
                ForEach(d.lists) { l in
                    Toggle(isOn: Binding(get: { lists.contains(l.id) }, set: { if $0 { lists.insert(l.id) } else { lists.remove(l.id) } })) { line(l.name, l.songs.count.songs) }.tint(Color.active)
                }
            }
        }
        let songs = Set((liked ? d.liked : []).map(\.id) + d.lists.filter { lists.contains($0.id) }.flatMap { $0.songs.map(\.id) }).count
        let any = songs > 0 || (albums && !d.albums.isEmpty)
        if any {
            Section {
                Toggle(isOn: $download) { line("Download the songs now", "Off: they are listed, and each one downloads when you play it") }.tint(Color.active)
            }
        }
        Section {
            if any { Button(songs > 0 ? "Move \(songs.songs)" : "Move the albums") { move(d) }.font(.keeps(17, .bold)) }
            Button("Choose another file") { data = nil; note = nil }
        } footer: {
            VStack(alignment: .leading, spacing: 8) {
                if !d.year.isEmpty || !d.all.isEmpty { Text("What you listened to is saved. See it in Profile, under Your year.") }
                if !d.tube.isEmpty { Text("Your YouTube listening is saved for Your year. The file does not say how long each song played, so each counts as 3 minutes.") }
                if songs > 0 { Text(download ? "The songs come from YouTube and take about \((songs * 3_500_000).fileSize). Use Wi-Fi, or they come over mobile data." : "The songs come from YouTube.") }
            }.font(.keeps(14))
        }.tint(Color.accent)
    }

    private func line(_ a: String, _ b: String) -> some View {
        VStack(alignment: .leading, spacing: 2) { Text(a).font(.keeps(17, .medium)); Text(b).font(.keeps(14)).foregroundStyle(Color.soft) }
    }

    private func move(_ d: SpotifyData) {
        // The last one asked for is done last, and liked songs matter most.
        if albums { d.albums.reversed().forEach { library.move(album: $0, later: !download) } }
        if liked { library.move("Liked songs", d.liked, favorites: true, later: !download) }
        for l in d.lists where lists.contains(l.id) { library.move(l.name, l.songs, later: !download) }
        data = nil; moves += 1
    }

    private func choose() {
        #if DEBUG
        if let s = ProcessInfo.processInfo.environment["KEEPS_YT"], let u = URL(string: s + "/spotify.zip") {
            Task { if let (d, _) = try? await URLSession.shared.data(from: u) { let f = URL.temporaryDirectory.appending(path: "spotify.zip"); try? d.write(to: f); await read([f]) } }
            return
        }
        #endif
        choosing = true
    }

    private func read(_ files: [URL]) async {
        reading = true; note = nil; defer { reading = false }
        let d = await Task.detached(priority: .userInitiated) {
            var d = SpotifyData()
            for f in files {
                let open = f.startAccessingSecurityScopedResource(); defer { if open { f.stopAccessingSecurityScopedResource() } }
                let inside = (FileManager.default.enumerator(at: f, includingPropertiesForKeys: nil)?.allObjects as? [URL] ?? []).filter { ["zip", "json", "csv", "tsv"].contains($0.pathExtension.lowercased()) }
                for u in inside.isEmpty ? [f] : inside {
                    guard let raw = try? Data(contentsOf: u) else { continue }
                    if raw.starts(with: [0x50, 0x4B]) { for z in Zip.files(raw) { d.read(z.data, name: z.name) } } else { d.read(raw, name: u.lastPathComponent) }
                }
            }
            return d
        }.value
        guard !d.empty else { note = "Choose the zip from Spotify or Google, or a CSV or text list of songs. From Google, the history must be in JSON."; return }
        await Listening.shared.keep(d)
        lists = Set(d.lists.map(\.id)); liked = true; albums = true; data = d
    }
}
