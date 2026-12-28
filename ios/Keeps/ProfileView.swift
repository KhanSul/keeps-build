import SwiftUI

/// Everything that is not music: looks, connected apps and space. Reached from Home.
struct ProfileView: View {
    @Environment(Library.self) private var library
    @Environment(\.dismiss) private var dismiss
    @AppStorage("appearance") private var appearance = 0
    @AppStorage("coverColor") private var coverColor = true
    @AppStorage("limitGB") private var limit = 0
    @AppStorage("connected") private var connected = Service.usual
    @State private var clearing = false
    @State private var backup: URL?
    @State private var year = false
    @State private var taste = false
    @State private var sound = false
    @State private var toys = false

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    VStack(spacing: 10) {
                        Avatar(side: 84)
                        Text("Your music").font(.keeps(24, .bold))
                        Text("\(library.tracks.count.songs), \(library.playlists.count == 1 ? "1 playlist" : "\(library.playlists.count) playlists")").font(.keeps(15)).foregroundStyle(Color.soft)
                    }.frame(maxWidth: .infinity).listRowBackground(Color.clear).listRowInsets(EdgeInsets())
                }
                Section {
                    row("Your year", "Songs, artists and every month so far") { year = true }
                    row("Your taste", library.saved.genres.map { $0.isEmpty ? nil : $0.prefix(3).joined(separator: ", ") } ?? "Genres and artists for your suggestions") { taste = true }
                    row("Sound", "Equalizer and headphones") { sound = true }
                    row("Sound toys", "Water out of the speaker, remix, mash two songs") { toys = true }
                    NavigationLink("Move from Spotify") { MoveView() }
                }
                Section("Appearance") {
                    SwiftUI.Picker("Appearance", selection: $appearance) { Text("System").tag(0); Text("Light").tag(1); Text("Dark").tag(2); Text("Pink").tag(Theme.pinkChoice) }.pickerStyle(.segmented).labelsHidden()
                    if appearance != Theme.pinkChoice { Toggle("Cover color in the player", isOn: $coverColor).tint(Color.active) }
                }
                Section {
                    NavigationLink { ConnectedApps() } label: {
                        HStack {
                            Text("Connected apps"); Spacer()
                            HStack(spacing: -7) { ForEach([Service.youtube, Service.spotify, Service.soundcloud] + Service.all.filter { connected.contains($0.id) }) { Logo(service: $0, side: 26) } }
                        }
                    }
                }
                Section {
                    LabeledContent("Used by songs", value: library.bytesHere.fileSize)
                    if !Videos.shared.here.isEmpty { LabeledContent("Used by videos", value: Videos.shared.bytes.fileSize) }
                    SwiftUI.Picker("Limit", selection: $limit) { Text("None").tag(0); ForEach([1, 2, 5, 10], id: \.self) { Text("\($0) GB").tag($0) } }
                        .onChange(of: limit) { library.makeRoom() }
                    Button("Download all songs") { library.bring(library.tracks.map(\.id)) }
                    Button("Remove all downloads") { clearing = true }
                } header: { Text("Space on this iPhone") } footer: { Text("Removing a download keeps the song and its YouTube link in your library, so you can download it again. Above the limit, songs you have not played for longest are removed. Favorites always stay.").font(.keeps(13)) }
                Section {
                    Button("Open iPhone settings for Keeps") { if let u = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(u) } }
                } header: { Text("Copied links") } footer: { Text("Set Paste from Other Apps to Allow, and Add picks up a copied link without asking. The setting appears after Add has asked once.").font(.keeps(13)) }
                Section {
                    NavigationLink { AppIconView() } label: { HStack { Text("App icon"); Spacer(); ArtCover(art: AppIconView.current, radius: 7, side: 30).frame(width: 30) } }
                } footer: { Text("Build one from a color and a shape, like a cover.").font(.keeps(13)) }
                Section {
                    if let backup { ShareLink("Save a backup file", item: backup).labelStyle(.titleOnly) }
                } header: { Text("Backup") } footer: { Text("A text file with every song, its link, your favorites and all playlists. Keep it in Files or send it to yourself.").font(.keeps(13)) }
            }
            .font(.keeps(17)).foregroundStyle(Color.ink)
            .fullScreenCover(isPresented: $year) { YearView() }
            .sheet(isPresented: $taste) { TastesView() }
            .sheet(isPresented: $sound) { SoundView() }
            .sheet(isPresented: $toys) { ToysView() }
            .task { backup = library.backup() }
            .scrollIndicators(.hidden).rosy().navigationTitle("Profile").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() }.font(.keeps(17, .medium)) } }
            .confirmationDialog("Remove all downloads? Your library, favorites and playlists stay.", isPresented: $clearing, titleVisibility: .visible) {
                Button("Remove all downloads", role: .destructive) { library.offload(library.tracks.map(\.id)) }
            }
        }
    }
}

private extension ProfileView {
    func row(_ name: String, _ words: String?, _ tap: @escaping () -> Void) -> some View {
        Button(action: tap) {
            HStack {
                VStack(alignment: .leading, spacing: 2) { Text(name); if let words { Text(words).font(.keeps(14)).foregroundStyle(Color.soft).lineLimit(1) } }
                Spacer(); Glyph("right", 13).foregroundStyle(Color.soft)
            }.contentShape(Rectangle())
        }.accessibilityElement(children: .ignore).accessibilityLabel(name).accessibilityAddTraits(.isButton)
    }
}

struct Avatar: View {
    var side: CGFloat = 34
    var body: some View {
        ArtCover(art: Art(seed: 41, mood: "dream", shape: .aurora, colors: ["#7CC6E8", "#F2A7C3", "#6D5DF0"], dark: 0.1, glow: 0.7, flow: 0.7), radius: side / 2, side: side).frame(width: side, height: side)
    }
}

struct Service: Identifiable {
    let id: String, name: String
    static let all = [Service(id: "yandexmusic", name: "Yandex Music"),
                      Service(id: "applemusic", name: "Apple Music")]
    static let youtube = Service(id: "youtubemusic", name: "YouTube")
    static let spotify = Service(id: "spotify", name: "Spotify")
    static let soundcloud = Service(id: "soundcloud", name: "SoundCloud")
    static let usual = "yandexmusic"
}

struct Logo: View {
    let service: Service
    var side: CGFloat = 44
    var body: some View {
        let shape = RoundedRectangle(cornerRadius: side * 0.225, style: .continuous)
        Image(service.id).resizable().scaledToFit().frame(width: side, height: side).clipShape(shape).overlay { shape.strokeBorder(Color.line, lineWidth: 0.5) }.accessibilityHidden(true)
    }
}

/// Where songs come from, and other services to mark as your own.
struct ConnectedApps: View {
    @AppStorage("connected") private var connected = Service.usual
    @State private var signingIn = false
    private let account = YouTubeAccount.shared
    var body: some View {
        let ids = connected.split(separator: ",").map(String.init)
        let on = Service.all.filter { ids.contains($0.id) }, off = Service.all.filter { !ids.contains($0.id) }
        Form {
            Section {
                working(.youtube, account.on ? "Your account is connected" : "Connect your account for your recommendations") {
                    Button(account.on ? "Disconnect" : "Connect") { if account.on { Task { await account.disconnect() } } else { signingIn = true } }
                        .buttonStyle(Connect(on: account.on)).accessibilityLabel(account.on ? "Disconnect YouTube" : "Connect YouTube")
                }
                NavigationLink { MoveView() } label: { working(.spotify, "Bring your playlists, liked songs and listening history") { EmptyView() } }
                working(.soundcloud, "Single songs by link") { Glyph("tick", 18) }
            } header: { Text("Sources") } footer: { Text("Connect YouTube to see your recommendations in Discover. Links work without an account, and songs from Spotify and SoundCloud are found on YouTube.").font(.keeps(13)) }
            if !on.isEmpty { Section("Connected") { ForEach(on) { row($0, true) } } }
            if !off.isEmpty { Section("Not connected") { ForEach(off) { row($0, false) } } }
        }
        .font(.keeps(17)).foregroundStyle(Color.ink)
        .scrollIndicators(.hidden).rosy().navigationTitle("Connected apps").navigationBarTitleDisplayMode(.inline)
        .sheet(isPresented: $signingIn) { SignInView() }
    }

    private func working(_ s: Service, _ words: String, @ViewBuilder _ end: () -> some View) -> some View {
        HStack(spacing: 14) {
            Logo(service: s)
            VStack(alignment: .leading, spacing: 3) { Text(s.name).font(.keeps(17, .medium)); Text(words).font(.keeps(14)).foregroundStyle(Color.soft) }
            Spacer(minLength: 0)
            end()
        }.padding(.vertical, 4)
    }

    private func row(_ s: Service, _ isOn: Bool) -> some View {
        HStack(spacing: 14) {
            Logo(service: s)
            Text(s.name).font(.keeps(17, .medium))
            Spacer()
            Button(isOn ? "Disconnect" : "Connect") {
                var ids = connected.split(separator: ",").map(String.init)
                if isOn { ids.removeAll { $0 == s.id } } else { ids.append(s.id) }
                withAnimation(.snappy) { connected = ids.joined(separator: ",") }
            }
            .buttonStyle(Connect(on: isOn))
            .accessibilityLabel("\(isOn ? "Disconnect" : "Connect") \(s.name)")
        }.padding(.vertical, 4)
    }
}

struct Connect: ButtonStyle {
    let on: Bool
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.font(.keeps(15, .medium)).lineLimit(1).fixedSize().padding(.horizontal, 14).frame(minHeight: 34)
            .foregroundStyle(on ? Color.soft : Color.ground).background(on ? Color.clear : Color.accent, in: Capsule())
            .overlay { if on { Capsule().strokeBorder(Color.line) } }.opacity(configuration.isPressed ? 0.6 : 1)
    }
}
