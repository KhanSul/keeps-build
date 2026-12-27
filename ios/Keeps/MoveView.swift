import SwiftUI
import UniformTypeIdentifiers

/// Brings everything over from Spotify, from the file Spotify gives people with their own data.
struct MoveView: View {
    @Environment(Library.self) private var library
    @State private var choosing = false
    @State private var reading = false
    @State private var note: String?
    @State private var data: SpotifyData?
    @State private var lists: Set<String> = []
    @State private var liked = true
    @State private var albums = true

    var body: some View {
        Form {
            let going = library.saved.adding.filter { a in ["file:", Library.liked, "album:"].contains { a.list?.hasPrefix($0) == true } }
            if !going.isEmpty { Section("Your move") { ForEach(going) { AddingRow(adding: $0).listRowInsets(EdgeInsets()) } } }
            if let data { found(data) } else { steps }
        }
        .font(.keeps(17)).foregroundStyle(Color.ink)
        .scrollIndicators(.hidden).navigationTitle("Move from Spotify").navigationBarTitleDisplayMode(.inline)
        .fileImporter(isPresented: $choosing, allowedContentTypes: [.zip, .json, .folder], allowsMultipleSelection: true) { r in
            if case .success(let files) = r { Task { await read(files) } }
        }
    }

    @ViewBuilder private var steps: some View {
        Section {
            step("Ask Spotify for your data", "On Spotify's privacy page, find Download your data and request Account data. For the years before the last one, request Extended streaming history as well.")
            Link("Open Spotify's page", destination: URL(string: "https://www.spotify.com/account/privacy/")!)
        }
        Section { step("Wait for Spotify's email", "It does not come at once. Download the file and leave it as it is, there is no need to unpack it.") }
        Section {
            step("Choose the file here", "Keeps finds your playlists, liked songs, saved albums and what you listened to. The file stays on this iPhone.")
            Button { choose() } label: { HStack { Text("Choose the file"); Spacer(); if reading { ProgressView() } } }.disabled(reading)
        } footer: { if let note { Text(note).font(.keeps(14)).foregroundStyle(Color.heart) } }
    }

    private func step(_ title: String, _ words: String) -> some View {
        VStack(alignment: .leading, spacing: 4) { Text(title).font(.keeps(17, .medium)); Text(words).font(.keeps(15)).foregroundStyle(Color.soft) }.padding(.vertical, 4)
    }

    @ViewBuilder private func found(_ d: SpotifyData) -> some View {
        if !d.liked.isEmpty || !d.albums.isEmpty {
            Section {
                if !d.liked.isEmpty { Toggle(isOn: $liked) { line("Liked songs", d.liked.count.songs + ", to Favorites") } }
                if !d.albums.isEmpty { Toggle(isOn: $albums) { line("Saved albums", d.albums.count == 1 ? "1 album" : "\(d.albums.count) albums") } }
            }
        }
        if !d.lists.isEmpty {
            Section("Playlists") {
                ForEach(d.lists) { l in
                    Toggle(isOn: Binding(get: { lists.contains(l.id) }, set: { if $0 { lists.insert(l.id) } else { lists.remove(l.id) } })) { line(l.name, l.songs.count.songs) }
                }
            }
        }
        let songs = Set((liked ? d.liked : []).map(\.id) + d.lists.filter { lists.contains($0.id) }.flatMap { $0.songs.map(\.id) }).count
        let any = songs > 0 || (albums && !d.albums.isEmpty)
        Section {
            if any { Button(songs > 0 ? "Move \(songs.songs)" : "Move the albums") { move(d) }.font(.keeps(17, .bold)) }
            Button("Choose another file") { data = nil; note = nil }
        } footer: {
            VStack(alignment: .leading, spacing: 8) {
                if !d.year.isEmpty || !d.all.isEmpty { Text("What you listened to is saved. See it in Profile, under Your year.") }
                if songs > 0 { Text("The songs come from YouTube and take about \((songs * 3_500_000).fileSize). Keep Keeps open while it looks them up. If you close it, it goes on next time.") }
            }.font(.keeps(14))
        }.tint(Color.ink)
    }

    private func line(_ a: String, _ b: String) -> some View {
        VStack(alignment: .leading, spacing: 2) { Text(a).font(.keeps(17, .medium)); Text(b).font(.keeps(14)).foregroundStyle(Color.soft) }
    }

    private func move(_ d: SpotifyData) {
        // The last one asked for is done last, and liked songs matter most.
        if albums { d.albums.reversed().forEach { library.move(album: $0) } }
        if liked { library.move("Liked songs", d.liked, favorites: true) }
        for l in d.lists where lists.contains(l.id) { library.move(l.name, l.songs) }
        data = nil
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
                let inside = (FileManager.default.enumerator(at: f, includingPropertiesForKeys: nil)?.allObjects as? [URL] ?? []).filter { $0.pathExtension == "json" }
                for u in inside.isEmpty ? [f] : inside {
                    guard let raw = try? Data(contentsOf: u) else { continue }
                    if raw.starts(with: [0x50, 0x4B]) { for z in Zip.files(raw) { d.read(z.data) } } else { d.read(raw) }
                }
            }
            return d
        }.value
        guard !d.empty else { note = "This is not Spotify's data file. Choose the zip file from Spotify's email."; return }
        await Listening.shared.keep(d)
        lists = Set(d.lists.map(\.id)); liked = true; albums = true; data = d
    }
}
