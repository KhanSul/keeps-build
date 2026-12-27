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
                    Button { year = true } label: { HStack { Text("Your year"); Spacer(); Glyph("right", 13).foregroundStyle(Color.soft) }.contentShape(Rectangle()) }
                    NavigationLink("Move from Spotify") { MoveView() }
                }
                Section("Appearance") {
                    SwiftUI.Picker("Appearance", selection: $appearance) { Text("System").tag(0); Text("Light").tag(1); Text("Dark").tag(2) }.pickerStyle(.segmented).labelsHidden()
                    Toggle("Cover color in the player", isOn: $coverColor).tint(.green)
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
            .task { backup = library.backup() }
            .scrollIndicators(.hidden).navigationTitle("Profile").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() }.font(.keeps(17, .medium)) } }
            .confirmationDialog("Remove all downloads? Your library, favorites and playlists stay.", isPresented: $clearing, titleVisibility: .visible) {
                Button("Remove all downloads", role: .destructive) { library.offload(library.tracks.map(\.id)) }
            }
        }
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

/// YouTube, Spotify and SoundCloud really work. The rest is for fun, and the page says so.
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
                working(.spotify, "Playlists, albums and songs by link. Everything at once: Profile, Move from Spotify") { Glyph("tick", 18) }
                working(.soundcloud, "Single songs by link") { Glyph("tick", 18) }
            } header: { Text("Working") } footer: { Text("Connected, YouTube's Music and Podcasts recommendations for you show in Discover. Saving from links works without an account. Songs from Spotify and SoundCloud links are found on YouTube. A Spotify link brings up to \(Spotify.most).").font(.keeps(13)) }
            if !on.isEmpty { Section("Connected, just for fun") { ForEach(on) { row($0, true) } } }
            if !off.isEmpty { Section("Not connected") { ForEach(off) { row($0, false) } } }
            Section {} footer: { Text("These are only for show. Connecting them does nothing.").font(.keeps(13)) }
        }
        .font(.keeps(17)).foregroundStyle(Color.ink)
        .scrollIndicators(.hidden).navigationTitle("Connected apps").navigationBarTitleDisplayMode(.inline)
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
            .foregroundStyle(on ? Color.soft : Color.ground).background(on ? Color.clear : Color.ink, in: Capsule())
            .overlay { if on { Capsule().strokeBorder(Color.line) } }.opacity(configuration.isPressed ? 0.6 : 1)
    }
}
