import SwiftUI
import UIKit

extension Color {
    private static func pair(_ light: UInt32, _ dark: UInt32, sheet: UInt32? = nil) -> Color {
        func c(_ v: UInt32) -> UIColor { UIColor(red: CGFloat(v >> 16 & 255) / 255, green: CGFloat(v >> 8 & 255) / 255, blue: CGFloat(v & 255) / 255, alpha: 1) }
        return Color(uiColor: UIColor { $0.userInterfaceStyle != .dark ? c(light) : $0.userInterfaceLevel == .elevated ? c(sheet ?? dark) : c(dark) })
    }
    private struct Palette { var ground, raised, popup, line, ink, soft, heart, accent, active: Color }
    private static let plain = Palette(
        ground: pair(0xFFFFFF, 0x000000, sheet: 0x1C1C1E),   // in the dark, sheets are lighter than the page below
        // See-through, so it sits well on any page color.
        raised: Color(uiColor: UIColor { $0.userInterfaceStyle == .dark ? UIColor(white: 1, alpha: 0.11) : UIColor(red: 0.1, green: 0.1, blue: 0.3, alpha: 0.055) }),
        popup: pair(0xFFFFFF, 0x1C1C1E), line: pair(0xE3E3E8, 0x2C2C2E, sheet: 0x3A3A3C), ink: pair(0x000000, 0xFFFFFF),
        soft: pair(0x5E5E63, 0xA6A6AC), heart: pair(0xFF2D55, 0xFF2D55), accent: pair(0x000000, 0xFFFFFF), active: .green)
    /// The pink look is always light.
    private static let rosy = Palette(
        ground: pair(0xFFF0F6, 0xFFF0F6), raised: Color(red: 0.95, green: 0.2, blue: 0.55, opacity: 0.12), popup: pair(0xFFF8FB, 0xFFF8FB),
        line: pair(0xF6C9DB, 0xF6C9DB), ink: pair(0x5A0F33, 0x5A0F33), soft: pair(0x96446B, 0x96446B), heart: pair(0xF52C7C, 0xF52C7C),
        accent: pair(0xD61C68, 0xD61C68), active: pair(0xF0498C, 0xF0498C))
    /// Read while a page draws itself, so every open page changes at once with the setting.
    private static var now: Palette { Theme.shared.pink ? rosy : plain }
    static var ground: Color { now.ground }
    static var raised: Color { now.raised }
    static var popup: Color { now.popup }
    static var line: Color { now.line }
    static var ink: Color { now.ink }
    static var soft: Color { now.soft }
    static var heart: Color { now.heart }
    /// Filled buttons and chosen things.
    static var accent: Color { now.accent }
    /// Switches that are on.
    static var active: Color { now.active }
}

/// Whether the pink look is on. Set where the appearance is applied.
@Observable final class Theme {
    static let shared = Theme()
    static let pinkChoice = 3
    var pink = UserDefaults.standard.integer(forKey: "appearance") == Theme.pinkChoice
}

/// What a page lies on: a plain color, or in pink a soft fade with a few hearts.
struct Ground: View {
    private static let hearts: [(x: CGFloat, y: CGFloat, size: CGFloat, turn: Double)] = [
        (0.90, 0.10, 34, 18), (0.08, 0.21, 22, -16), (0.72, 0.31, 16, 10), (0.94, 0.45, 26, -12), (0.05, 0.52, 40, 14),
        (0.55, 0.62, 18, -20), (0.88, 0.72, 46, 16), (0.16, 0.80, 24, -10), (0.62, 0.90, 30, 12)]
    var body: some View {
        if Theme.shared.pink {
            GeometryReader { g in
                LinearGradient(colors: [Color.ground, Color(red: 1, green: 0.83, blue: 0.91)], startPoint: .top, endPoint: .bottom)
                ForEach(Self.hearts.indices, id: \.self) { i in
                    let h = Self.hearts[i]
                    Glyph("heart", h.size, fill: true).foregroundStyle(Color.heart.opacity(0.10)).rotationEffect(.degrees(h.turn)).position(x: g.size.width * h.x, y: g.size.height * h.y)
                }
            }.ignoresSafeArea().accessibilityHidden(true)
        } else { Color.ground.ignoresSafeArea() }
    }
}

/// The way back. It stands above the page instead of in it, so it is there however far the page is scrolled.
struct Pinned<Page: View, More: View>: View {
    @Environment(\.dismiss) private var dismiss
    @ViewBuilder let page: Page
    @ViewBuilder let more: More
    var body: some View {
        VStack(spacing: 0) {
            HStack { Button { dismiss() } label: { Icon(name: "left") }.accessibilityLabel("Back"); Spacer(); more }.padding(.horizontal, 8)
            page
        }
    }
}
extension Pinned where More == EmptyView { init(@ViewBuilder page: () -> Page) { self.init(page: page, more: { EmptyView() }) } }

/// Aeonik everywhere. It has no Cyrillic letters, so those come from the iPhone's own font in the same weight.
extension UIFont {
    enum Heft: String { case regular = "Aeonik-Regular", medium = "Aeonik-Medium", bold = "Aeonik-Bold" }
    static func keeps(_ size: CGFloat, _ heft: Heft = .regular) -> UIFont {
        let system = UIFont.systemFont(ofSize: size, weight: heft == .regular ? .regular : heft == .medium ? .medium : .bold)
        guard let f = UIFont(name: heft.rawValue, size: size) else { return system }
        // Figures of equal width, so running times do not jitter.
        let even: [[UIFontDescriptor.FeatureKey: Int]] = [[.type: kNumberSpacingType, .selector: kMonospacedNumbersSelector]]
        return UIFont(descriptor: f.fontDescriptor.addingAttributes([.cascadeList: [system.fontDescriptor], .featureSettings: even]), size: size)
    }
}

extension Font {
    static func keeps(_ size: CGFloat, _ heft: UIFont.Heft = .regular) -> Font { Font(UIFont.keeps(size, heft)) }
}

@MainActor
enum Covers {
    private static let cache = NSCache<NSString, UIImage>()
    private static var tints: [String: Tint] = [:]
    static func tint(_ id: String) -> Tint? {
        if let t = tints[id] { return t }
        guard let i = image(id), let t = Tint(i) else { return nil }
        tints[id] = t; return t
    }
    static func image(_ id: String) -> UIImage? {
        if let i = cache.object(forKey: id as NSString) { return i }
        guard let i = UIImage(contentsOfFile: Files.cover(id).path) else { return nil }
        cache.setObject(i, forKey: id as NSString)
        return i
    }
}

struct Cover: View {
    @Environment(Library.self) private var library
    let id: String?
    var radius: CGFloat = 6
    var body: some View {
        let _ = library.coverRound
        Color.raised.aspectRatio(1, contentMode: .fit)
            .overlay {
                if let id, let i = Covers.image(id) { Image(uiImage: i).resizable().scaledToFill() }
                else { GeometryReader { g in Glyph("volume-2", g.size.width * 0.34).foregroundStyle(Color.soft).frame(width: g.size.width, height: g.size.height) } }
            }
            .clipShape(RoundedRectangle(cornerRadius: radius, style: .continuous))
            .accessibilityHidden(true)
    }
}

struct WebCover: View {
    let url: String?
    var radius: CGFloat = 6
    var body: some View {
        Color.raised.aspectRatio(1, contentMode: .fit)
            .overlay { AsyncImage(url: url.flatMap(URL.init)) { $0.resizable().scaledToFill() } placeholder: { Color.clear } }
            .clipShape(RoundedRectangle(cornerRadius: radius, style: .continuous)).accessibilityHidden(true)
    }
}

/// An icon from Teenyicons. They are drawn on a 15 point grid; `fill` picks the solid drawing.
struct Glyph: View {
    let name: String, size: CGFloat
    init(_ name: String, _ size: CGFloat = 20, fill: Bool = false) { self.name = "i." + name + (fill ? ".fill" : ""); self.size = size }
    var body: some View { Image(name).resizable().scaledToFit().frame(width: size, height: size) }
}

/// A glyph with a full-size touch target.
struct Icon: View {
    let name: String
    var size: CGFloat = 20
    var fill = false
    var body: some View { Glyph(name, size, fill: fill).frame(width: 44, height: 44).contentShape(Rectangle()) }
}

struct Pill: ButtonStyle {
    var strong = false
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.font(.keeps(16, .medium)).lineLimit(1).minimumScaleFactor(0.8)
            .padding(.horizontal, 18).frame(minHeight: 46)
            .foregroundStyle(strong ? Color.ground : Color.ink)
            .background(strong ? Color.accent : Color.raised, in: Capsule())
            .opacity(configuration.isPressed ? 0.6 : 1)
    }
}

struct Heading: View {
    let text: String
    init(_ text: String) { self.text = text }
    var body: some View {
        HStack(spacing: 8) { if Theme.shared.pink { Glyph("heart", 15, fill: true).foregroundStyle(Color.heart).accessibilityHidden(true) }; Text(text).font(.keeps(21, .bold)).foregroundStyle(Color.ink).accessibilityAddTraits(.isHeader) }
            .frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 20).padding(.top, 30).padding(.bottom, 6)
    }
}

struct Ring: View {
    let value: Double
    var body: some View {
        ZStack {
            Circle().stroke(Color.line, lineWidth: 2)
            Circle().trim(from: 0, to: max(0.06, min(1, value))).stroke(Color.ink, style: StrokeStyle(lineWidth: 2, lineCap: .round)).rotationEffect(.degrees(-90))
        }.frame(width: 14, height: 14).animation(.linear(duration: 0.2), value: value)
    }
}

extension View {
    /// A form on the pink page in the pink look. Otherwise as iOS draws it.
    func rosy() -> some View { scrollContentBackground(Theme.shared.pink ? .hidden : .automatic).background { if Theme.shared.pink { Ground() } } }
    /// The see-through material of floating bars: Liquid Glass where the iPhone has it.
    @ViewBuilder func floating(_ radius: CGFloat) -> some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        if #available(iOS 26, *) { glassEffect(.regular, in: shape) }
        else { background(.regularMaterial, in: shape).overlay { shape.stroke(Color.line, lineWidth: 0.5) }.shadow(color: .black.opacity(0.12), radius: 14, y: 5) }
    }
}

/// The search bar at the top of a page.
struct SearchField: View {
    let prompt: String
    @Binding var text: String
    var busy = false
    var search: () -> Void = {}
    var body: some View {
        HStack(spacing: 10) {
            Glyph("search", 17).foregroundStyle(Color.soft)
            TextField(prompt, text: $text).autocorrectionDisabled().submitLabel(.search).onSubmit(search)
            if busy { ProgressView() }
            else if !text.isEmpty { Button { text = "" } label: { Glyph("x-circle", 17, fill: true).foregroundStyle(Color.soft).frame(width: 34, height: 44).contentShape(Rectangle()) }.accessibilityLabel("Clear") }
        }.padding(.horizontal, 14).font(.keeps(16)).frame(height: 44).background(Color.raised, in: RoundedRectangle(cornerRadius: 13, style: .continuous)).padding(.horizontal, 20).padding(.top, 8)
    }
}

/// A finger moving left over a row. UIKit, because a SwiftUI drag here would stop the page from scrolling.
struct SwipeLeft: UIGestureRecognizerRepresentable {
    let on: Bool
    let moved: (CGFloat) -> Void
    let ended: (CGFloat) -> Void

    func makeCoordinator(converter: CoordinateSpaceConverter) -> Rules { Rules { v in v.x < 0 && abs(v.x) > abs(v.y) * 1.5 } }
    func makeUIGestureRecognizer(context: Context) -> UIPanGestureRecognizer {
        let g = UIPanGestureRecognizer(); g.delegate = context.coordinator; g.maximumNumberOfTouches = 1; return g
    }
    func updateUIGestureRecognizer(_ g: UIPanGestureRecognizer, context: Context) { g.isEnabled = on }
    func handleUIGestureRecognizerAction(_ g: UIPanGestureRecognizer, context: Context) {
        let x = min(0, g.translation(in: g.view).x)
        switch g.state {
        case .changed: moved(x)
        case .ended: ended(x)
        case .cancelled, .failed: ended(0)
        default: break
        }
    }

    final class Rules: NSObject, UIGestureRecognizerDelegate {
        var begins: (CGPoint) -> Bool
        init(_ begins: @escaping (CGPoint) -> Bool) { self.begins = begins }
        func gestureRecognizerShouldBegin(_ g: UIGestureRecognizer) -> Bool {
            guard let v = (g as? UIPanGestureRecognizer)?.velocity(in: g.view) else { return false }
            return begins(v)
        }
        /// The page waits until this is known not to be a swipe, which is at once for a finger moving another way.
        func gestureRecognizer(_ g: UIGestureRecognizer, shouldBeRequiredToFailBy other: UIGestureRecognizer) -> Bool { other.view is UIScrollView }
    }
}

/// A finger pulling a scrolled page down from its top. Works at once, also while the page is still coming to rest.
struct PullDown: UIGestureRecognizerRepresentable {
    let on: Bool
    let moved: (CGFloat) -> Void
    /// Gets the distance the finger was heading for, so a short flick counts too.
    let ended: (CGFloat) -> Void

    func makeCoordinator(converter: CoordinateSpaceConverter) -> SwipeLeft.Rules { SwipeLeft.Rules { v in v.y > abs(v.x) } }
    func makeUIGestureRecognizer(context: Context) -> UIPanGestureRecognizer {
        let g = UIPanGestureRecognizer(); g.delegate = context.coordinator; g.maximumNumberOfTouches = 1; return g
    }
    func updateUIGestureRecognizer(_ g: UIPanGestureRecognizer, context: Context) {
        let on = on; context.coordinator.begins = { v in on && v.y > abs(v.x) }
    }
    func handleUIGestureRecognizerAction(_ g: UIPanGestureRecognizer, context: Context) {
        let y = max(0, g.translation(in: nil).y)   // in the window, because the page itself moves
        switch g.state {
        case .changed: moved(y)
        case .ended: ended(y + g.velocity(in: nil).y * 0.15)
        case .cancelled, .failed: ended(0)
        default: break
        }
    }
}

/// The song whose name is being changed. The question is asked once for all rows, because a row can scroll away under it.
@MainActor @Observable final class Renaming { static let shared = Renaming(); var song: Track? }

struct RenameSong: ViewModifier {
    @State private var title = ""
    @State private var artist = ""
    func body(content: Content) -> some View {
        let r = Renaming.shared
        content.alert("Change name", isPresented: Binding(get: { r.song != nil }, set: { if !$0 { r.song = nil } }), presenting: r.song) { t in
            TextField("Title", text: $title); TextField("Artist", text: $artist)
            Button("Cancel", role: .cancel) {}
            Button("Save") { Library.shared.rename(song: t.id, title, artist) }
        }.onChange(of: r.song) { _, t in if let t { title = t.title; artist = t.artist } }
    }
}

struct SongRow: View {
    @Environment(Library.self) private var library
    @Environment(Player.self) private var player
    let track: Track
    /// Takes the song out of the list it is shown in. Without it, a swipe deletes the song.
    var remove: (() -> Void)?
    var place = "playlist"
    var swipes = true
    var inset: CGFloat = 20
    let play: () -> Void
    @State private var x: CGFloat = 0
    private static let far: CGFloat = 110

    var body: some View {
        row.background(x < 0 ? Color.ground : .clear).offset(x: x)
            .background {
                if x < 0 {
                    HStack(spacing: 8) { Glyph("bin", 18); Text(remove == nil ? "Delete" : "Remove").font(.keeps(15, .medium)) }
                        .foregroundStyle(.white).opacity(x < -Self.far ? 1 : 0.6).padding(.trailing, 20)
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .trailing).background(Color.heart)
                }
            }
            .gesture(SwipeLeft(on: swipes, moved: { x = $0 }, ended: { end in
                if end < -Self.far { x = 0; if let remove { remove() } else { library.delete([track.id]) } }
                else { withAnimation(.snappy) { x = 0 } }
            }))
    }

    private var row: some View {
        let current = player.current == track.id
        return HStack(spacing: 0) {
            Button(action: play) {
                HStack(spacing: 13) {
                    Cover(id: track.id).frame(width: 52, height: 52)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(track.title).font(.keeps(16, current ? .bold : .medium)).lineLimit(1).foregroundStyle(Color.ink)
                        HStack(spacing: 6) {
                            if let p = library.arriving[track.id] { Ring(value: p).accessibilityElement().accessibilityLabel("Downloading") }
                            else if !library.isHere(track.id) { Glyph("cloud", 15).accessibilityElement().accessibilityLabel("Not downloaded") }
                            else if current { Glyph("volume-2", 13, fill: true).accessibilityElement().accessibilityLabel("Playing") }
                            Text(track.artist).font(.keeps(14)).lineLimit(1)
                        }.foregroundStyle(Color.soft)
                    }
                    Spacer(minLength: 0)
                }.contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .contextMenu { menu }   // only here: on the whole row it would take the hold away from the heart
            HeartButton(song: track.id).frame(width: 44, height: 52)
            Menu { menu } label: { Icon(name: "more-horizontal", size: 18).foregroundStyle(Color.soft) }.accessibilityLabel("More").accessibilityIdentifier("more \(track.title)")
        }
        .padding(.leading, inset).padding(.trailing, 8).padding(.vertical, 5)
    }

    @ViewBuilder private var menu: some View {
        Button("Play next", image: ImageResource(name: "i.next", bundle: .main)) { player.playNext(track.id) }
        Button("Play last", image: ImageResource(name: "i.list-layout", bundle: .main)) { player.playLast(track.id) }
        Button("Play songs like this", image: ImageResource(name: "i.wand", bundle: .main)) { Task { await player.radio(track) } }
        Button("Add to playlist", image: ImageResource(name: "i.folder-plus", bundle: .main)) { Picker.shared.openInMiddle(track.id) }
        if library.isGuest(track.id) { Button("Save to library", image: ImageResource(name: "i.add", bundle: .main)) { library.keep(track.id); library.say("Saved to your library") } }
        else if library.isHere(track.id) { Button("Remove download", image: ImageResource(name: "i.minus-circle", bundle: .main)) { library.offload([track.id]) } }
        else { Button("Download", image: ImageResource(name: "i.download", bundle: .main)) { library.bring([track.id]) } }
        Button("Copy YouTube link", image: ImageResource(name: "i.link", bundle: .main)) { library.copyLink(track) }
        Button("Watch video", image: ImageResource(name: "i.tv", bundle: .main)) { player.watch(track, among: library.around(track.id, library.newest)) }
        if Videos.shared.here.contains(track.id) || Videos.shared.arriving[track.id] != nil {
            Button(Videos.shared.here.contains(track.id) ? "Delete video" : "Stop saving the video", image: ImageResource(name: "i.bin", bundle: .main)) { Videos.shared.delete(track.id) }
        }
        if let remove { Button("Remove from \(place)", image: ImageResource(name: "i.minus-circle", bundle: .main), action: remove) }
        if !library.isGuest(track.id) {
            Button("Change name", image: ImageResource(name: "i.edit", bundle: .main)) { Renaming.shared.song = track }
            Button("Delete from library", image: ImageResource(name: "i.bin", bundle: .main), role: .destructive) { library.delete([track.id]) }
        }
    }
}
