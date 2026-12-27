import SwiftUI
import WidgetKit
import AppIntents

@main
struct KeepsWidgets: WidgetBundle {
    var body: some Widget {
        FavoritesWidget()
        NowWidget()
        FavoritesControl()
    }
}

struct Moment: TimelineEntry {
    var date = Date()
    var shown: Shown?
    var cover: UIImage?
}

/// The app asks for a redraw when something changes, so there is no schedule.
struct Moments: TimelineProvider {
    private func now() -> Moment {
        let s = Shown.read()
        return Moment(shown: s, cover: s?.cover == true ? Shown.picture.flatMap { UIImage(contentsOfFile: $0.path) } : nil)
    }
    func placeholder(in context: Context) -> Moment { Moment() }
    func getSnapshot(in context: Context, completion: @escaping (Moment) -> Void) { completion(now()) }
    func getTimeline(in context: Context, completion: @escaping (Timeline<Moment>) -> Void) { completion(Timeline(entries: [now()], policy: .never)) }
}

struct FavoritesWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "favorites", provider: Moments()) { _ in FavoritesView() }
            .configurationDisplayName("Favorites")
            .description("Play or shuffle your Favorites.")
            .supportedFamilies([.systemSmall, .accessoryCircular])
    }
}

struct NowWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "now", provider: Moments()) { NowView(moment: $0) }
            .configurationDisplayName("Now playing")
            .description("The current song, and your Favorites.")
            .supportedFamilies([.systemMedium, .accessoryRectangular])
    }
}

struct FavoritesControl: ControlWidget {
    var body: some ControlWidgetConfiguration {
        StaticControlConfiguration(kind: "app.keeps.personal.favorites") {
            ControlWidgetButton(action: PlayFavorites()) { Label("Play Favorites", systemImage: "heart.fill") }
        }
        .displayName("Play Favorites")
        .description("Starts your Favorites in Keeps.")
    }
}

extension Color {
    static let rose = Color(red: 1, green: 45 / 255, blue: 85 / 255)
    static let peach = Color(red: 1, green: 154 / 255, blue: 123 / 255)
    static let plum = Color(red: 142 / 255, green: 31 / 255, blue: 107 / 255)
}

/// The Favorites cover, redrawn: its three colors and its rings. Deeper in the dark.
struct Glow: View {
    @Environment(\.colorScheme) private var scheme
    var body: some View {
        ZStack {
            LinearGradient(colors: [.peach, .rose, .plum], startPoint: .topLeading, endPoint: .bottomTrailing)
            GeometryReader { g in
                ForEach(1..<5) { n in
                    Circle().stroke(Color.white.opacity(0.2 - Double(n) * 0.035), lineWidth: 1.5)
                        .frame(width: g.size.height * 0.4 * CGFloat(n), height: g.size.height * 0.4 * CGFloat(n))
                        .position(x: g.size.width * 0.86, y: g.size.height * 0.16)
                }
            }
            Color.black.opacity(scheme == .dark ? 0.35 : 0.08)
        }
    }
}

/// A round button's face. When the Home Screen is tinted or clear, only shapes and opacity are left,
/// so the white disc has to turn see-through or its symbol would vanish in it.
struct Disc: View {
    @Environment(\.widgetRenderingMode) private var mode
    let symbol: String, size: CGFloat
    var strong = false
    var body: some View {
        let solid = strong && mode == .fullColor
        Image(systemName: symbol).font(.system(size: size * 0.38, weight: .bold))
            .foregroundStyle(solid ? Color.rose : Color.white)
            .frame(width: size, height: size)
            .background(Color.white.opacity(solid ? 1 : strong ? 0.3 : 0.18), in: Circle())
            .widgetAccentable(strong)
    }
}

struct FavoritesView: View {
    @Environment(\.widgetFamily) private var family
    var body: some View {
        if family == .accessoryCircular {
            Button(intent: PlayFavorites()) {
                ZStack {
                    AccessoryWidgetBackground()
                    VStack(spacing: 2) {
                        Image(systemName: "heart.fill").font(.system(size: 22)).widgetAccentable()
                        Image(systemName: "play.fill").font(.system(size: 11))
                    }
                }
            }
            .buttonStyle(.plain).accessibilityLabel("Play Favorites")
            .containerBackground(for: .widget) {}
        } else {
            Favorites().containerBackground(for: .widget) { Glow() }
        }
    }
}

/// The name, a big play button and shuffle.
struct Favorites: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Image(systemName: "heart.fill").font(.system(size: 22)).widgetAccentable()
            Text("Favorites").font(.system(size: 17, weight: .bold)).padding(.top, 4)
            Spacer(minLength: 4)
            HStack(alignment: .bottom) {
                Button(intent: PlayFavorites()) { Disc(symbol: "play.fill", size: 54, strong: true) }.accessibilityLabel("Play Favorites")
                Spacer(minLength: 4)
                Button(intent: ShuffleFavorites()) { Disc(symbol: "shuffle", size: 40) }.accessibilityLabel("Shuffle Favorites")
            }
            .buttonStyle(.plain)
        }
        .foregroundStyle(.white)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
    }
}

struct NowView: View {
    @Environment(\.widgetFamily) private var family
    let moment: Moment

    var body: some View {
        if family == .accessoryRectangular { line.containerBackground(for: .widget) {} }
        else { wide.containerBackground(for: .widget) { Glow().overlay(Color.black.opacity(moment.shown == nil ? 0 : 0.2)) } }
    }

    @ViewBuilder private var wide: some View {
        if let s = moment.shown {
            HStack(spacing: 14) {
                Color.white.opacity(0.16).aspectRatio(1, contentMode: .fit)
                    .overlay {
                        if let c = moment.cover { Image(uiImage: c).resizable().widgetAccentedRenderingMode(.desaturated).scaledToFill() }
                        else { Image(systemName: "music.note").font(.system(size: 30)) }
                    }
                    .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text(s.title).font(.system(size: 16, weight: .bold)).lineLimit(2)
                    Text(s.artist).font(.system(size: 13)).opacity(0.75).lineLimit(1)
                    Spacer(minLength: 4)
                    HStack(spacing: 8) {
                        Button(intent: PlayOrPause()) { Disc(symbol: s.playing ? "pause.fill" : "play.fill", size: 40, strong: true) }.accessibilityLabel(s.playing ? "Pause" : "Play")
                        Button(intent: NextSong()) { Disc(symbol: "forward.fill", size: 40) }.accessibilityLabel("Next song")
                        Spacer(minLength: 0)
                        Button(intent: PlayFavorites()) { Disc(symbol: "heart.fill", size: 40) }.accessibilityLabel("Play Favorites")
                    }
                    .buttonStyle(.plain)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .foregroundStyle(.white)
        } else {
            Favorites()
        }
    }

    @ViewBuilder private var line: some View {
        if let s = moment.shown {
            Button(intent: PlayOrPause()) { row(s.playing ? "pause.fill" : "play.fill", s.title, s.artist) }.buttonStyle(.plain)
        } else {
            Button(intent: PlayFavorites()) { row("heart.fill", "Play Favorites", "Keeps") }.buttonStyle(.plain)
        }
    }

    private func row(_ symbol: String, _ title: String, _ under: String) -> some View {
        HStack(spacing: 8) {
            Image(systemName: symbol).font(.system(size: 20)).frame(width: 24).widgetAccentable()
            VStack(alignment: .leading, spacing: 1) {
                Text(title).font(.headline).lineLimit(1)
                Text(under).font(.caption).lineLimit(1)
            }
            Spacer(minLength: 0)
        }
        .contentShape(Rectangle())
    }
}
