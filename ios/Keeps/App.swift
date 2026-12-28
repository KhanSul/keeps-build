import SwiftUI
import AppIntents

final class AppDelegate: NSObject, UIApplicationDelegate {
    func application(_ a: UIApplication, handleEventsForBackgroundURLSession id: String, completionHandler: @escaping () -> Void) {
        Downloads.shared.finishedEvents = completionHandler
        Task { @MainActor in _ = Library.shared }
    }

    /// Upright, except while a video is open.
    static var turns = UIInterfaceOrientationMask.portrait
    func application(_ a: UIApplication, supportedInterfaceOrientationsFor w: UIWindow?) -> UIInterfaceOrientationMask { Self.turns }
}

@main
struct KeepsApp: App {
    @UIApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    @Environment(\.scenePhase) private var phase
    @AppStorage("appearance") private var appearance = 0

    var body: some Scene {
        WindowGroup {
            Root()
                .environment(Library.shared).environment(Player.shared).environment(Picker.shared)
                .tint(Color.accent)
                .onOpenURL { url in
                    if url.host() == "add" {
                        let text = url.absoluteString.removingPercentEncoding ?? url.absoluteString
                        if !Library.shared.add(link: text) { Library.shared.say("Keeps opens YouTube, Spotify and SoundCloud links") }
                    }
                }
                .onChange(of: appearance, initial: true) { dress() }
                .onChange(of: phase, initial: true) { _, p in
                    dress()
                    if p == .active { Library.shared.start() } else if p == .background { Library.shared.stop() }
                }
                #if DEBUG
                .task {
                    let e = ProcessInfo.processInfo.environment
                    if let s = e["KEEPS_SONGS"] { for id in s.split(separator: ",").reversed() where Library.shared.track("yt_" + id) == nil { Library.shared.add(videoId: String(id)) } }
                    if let s = e["KEEPS_LOOK"], let n = Int(s) { appearance = n }
                    if let s = e["KEEPS_LISTS"] { for n in s.split(separator: ",").reversed() where !Library.shared.playlists.contains(where: { $0.name == n }) { Library.shared.newPlaylist(String(n), with: []) } }
                }
                #endif
        }
    }
}

extension KeepsApp {
    /// Set on the window, because SwiftUI's own setting does not reach a page that is already open, such as Profile.
    private func dress() {
        for case let s as UIWindowScene in UIApplication.shared.connectedScenes { for w in s.windows { w.overrideUserInterfaceStyle = [1: .light, 2: .dark, Theme.pinkChoice: .light][appearance] ?? .unspecified } }
        Theme.shared.pink = appearance == Theme.pinkChoice
    }
}

/// "Save to Keeps" in the Shortcuts app. A shortcut with this action shows up in YouTube's Share menu.
struct SaveToKeeps: AppIntent {
    static let title: LocalizedStringResource = "Save to Keeps"
    static let description = IntentDescription("Saves the song or playlist from a YouTube, Spotify or SoundCloud link.")
    static let openAppWhenRun = false

    @Parameter(title: "Link") var link: String
    static var parameterSummary: some ParameterSummary { Summary("Save \(\.$link) to Keeps") }

    @MainActor func perform() async throws -> some IntentResult & ProvidesDialog {
        guard Library.shared.add(link: link) else { return .result(dialog: "Keeps opens YouTube, Spotify and SoundCloud links.") }
        // Find the audio and hand the download to iOS, which finishes it even though Keeps is not open.
        await Library.shared.step()
        Library.shared.saveNow()
        return .result(dialog: Library.shared.offline ? "Keeps will save it when you are online" : "Saving to Keeps")
    }
}

struct KeepsShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(intent: SaveToKeeps(), phrases: ["Save to \(.applicationName)"], shortTitle: "Save to Keeps", systemImageName: "heart")
        AppShortcut(intent: PlayFavorites(), phrases: ["Play Favorites in \(.applicationName)", "Play my \(.applicationName) Favorites"], shortTitle: "Play Favorites", systemImageName: "heart.fill")
        AppShortcut(intent: ShuffleFavorites(), phrases: ["Shuffle Favorites in \(.applicationName)", "Shuffle my \(.applicationName) Favorites"], shortTitle: "Shuffle Favorites", systemImageName: "shuffle")
        AppShortcut(intent: PlayOrPause(), phrases: ["Play or pause \(.applicationName)"], shortTitle: "Play or pause", systemImageName: "playpause.fill")
        AppShortcut(intent: NextSong(), phrases: ["Next song in \(.applicationName)"], shortTitle: "Next song", systemImageName: "forward.fill")
    }
}

enum Place: Hashable { case home, discover, library, add }

struct Root: View {
    @Environment(Library.self) private var library
    @Environment(Player.self) private var player
    @Environment(Picker.self) private var picker
    @Environment(\.accessibilityReduceMotion) private var still
    @State private var place = Place.home
    @State private var adding = false
    @State private var path = NavigationPath()
    @State private var asking = false

    init() {
        let a = UITabBarItem.appearance()
        for s in [UIControl.State.normal, .selected] { a.setTitleTextAttributes([.font: UIFont.keeps(11, .medium)], for: s) }
        UINavigationBar.appearance().titleTextAttributes = [.font: UIFont.keeps(17, .bold)]
        UISegmentedControl.appearance().setTitleTextAttributes([.font: UIFont.keeps(14, .medium)], for: .normal)
    }

    var body: some View {
        @Bindable var picker = picker
        @Bindable var player = player
        ZStack {
            Ground()
            TabView(selection: $place) {
                page(HomeView(), "Home", "home", .home)
                page(DiscoverView(visible: place == .discover), "Discover", "compass", .discover)
                page(LibraryView(path: $path), "Library", "layers", .library)
                Color.ground.ignoresSafeArea().tabItem { Label("Add", image: "i.add") }.tag(Place.add)
            }
            .tint(Color.accent)
            .sheet(isPresented: $picker.naming) { NewPlaylistView(song: picker.namingSong) }
            .accessibilityHidden(player.open)
            // Add is a button that happens to live in the bar: it opens over whatever is showing.
            .onChange(of: place) { old, new in if new == .add { place = old; adding = true } }
            if player.open { PlayerView(open: $player.open).transition(still ? .opacity : .move(edge: .bottom)).zIndex(2) }
            PickerOverlay().zIndex(3)
            if let t = library.toast {
                HStack(spacing: 14) {
                    Text(t).multilineTextAlignment(.center).accessibilityIdentifier("toast")
                    if library.undo != nil { Button("Undo") { library.putBack() }.font(.keeps(15, .bold)).underline() }
                }.font(.keeps(15, .medium)).foregroundStyle(Color.ground)
                    .padding(.horizontal, 18).padding(.vertical, 12).background(Color.accent, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
                    .frame(maxHeight: .infinity, alignment: .top).padding(.top, 8).padding(.horizontal, 20)
                    .allowsHitTesting(library.undo != nil).transition(.opacity).zIndex(4)
            }
        }
        .modifier(RenameSong())
        .ignoresSafeArea(.keyboard)
        .animation(.snappy(duration: 0.32), value: player.open)
        .animation(.easeOut(duration: 0.18), value: library.toast)
        .fullScreenCover(isPresented: Binding(get: { Videos.shared.full }, set: { Videos.shared.full = $0 })) { VideoView() }
        .sheet(isPresented: $adding, onDismiss: { library.clearFinished(); library.offered = nil }) { AddView { list in adding = false; place = .library; path = NavigationPath([list.uuidString]) } }
        .sheet(isPresented: $asking) { TastesView(first: true) }
        .onAppear {
            #if DEBUG
            // Only the test about it wants the question.
            if ProcessInfo.processInfo.environment["KEEPS_TASTE"] == nil { return }
            #endif
            if library.asks { asking = true }
        }
    }

    private func page(_ v: some View, _ title: String, _ icon: String, _ p: Place) -> some View {
        v.safeAreaInset(edge: .bottom, spacing: 0) { mini }
            // Keeps the clock readable when a list scrolls under it.
            .overlay(alignment: .top) { Color.clear.frame(height: 0).background(alignment: .bottom) { Color.ground.opacity(0.94).ignoresSafeArea() } }
            .tabItem { Label(title, image: "i." + icon + (place == p ? ".fill" : "")) }.tag(p)
    }

    @ViewBuilder private var mini: some View {
        if let id = player.current, let t = library.track(id) {
            HStack(spacing: 0) {
                Button { player.open = true } label: {
                    HStack(spacing: 11) {
                        Cover(id: id, radius: 8).frame(width: 40, height: 40)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(t.title).font(.keeps(15, .medium)).foregroundStyle(Color.ink)
                            Text(t.artist).font(.keeps(13)).foregroundStyle(Color.soft)
                        }.lineLimit(1)
                        Spacer(minLength: 0)
                    }.contentShape(Rectangle())
                }.buttonStyle(.plain).accessibilityIdentifier("mini")
                    // Sideways goes to the next song or back, up opens the player.
                    .simultaneousGesture(DragGesture(minimumDistance: 24).onEnded { v in
                        let x = v.translation.width, y = v.translation.height
                        if abs(x) > 60, abs(x) > abs(y) * 1.5 { x < 0 ? player.next() : player.previous() } else if y < -30 { player.open = true }
                    })
                HeartButton(song: id).frame(width: 44, height: 44)
                Button { player.toggle() } label: {
                    if player.loading || player.waiting { ProgressView().frame(width: 44, height: 44) } else { Icon(name: player.playing ? "pause" : "play", size: 20, fill: true) }
                }.foregroundStyle(Color.ink).accessibilityLabel(player.playing ? "Pause" : "Play")
            }
            .padding(.leading, 9).padding(.trailing, 6).padding(.vertical, 7)
            .floating(20).padding(.horizontal, 14).padding(.bottom, 8)
        }
    }
}
