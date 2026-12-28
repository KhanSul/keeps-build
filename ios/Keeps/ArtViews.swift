import SwiftUI
import PhotosUI

/// Draws covers away from the main thread and keeps the results.
final class Gallery: @unchecked Sendable {
    static let shared = Gallery()
    private let cache = NSCache<NSString, UIImage>()
    private let queue = DispatchQueue(label: "app.keeps.art", qos: .userInitiated)
    init() { cache.totalCostLimit = 60_000_000 }

    private func key(_ a: Art, _ n: Int) -> NSString {
        var b = a; b.icon = nil; b.mood = ""
        return "\(n) \(b)" as NSString
    }
    func ready(_ a: Art, _ n: Int) -> UIImage? { cache.object(forKey: key(a, n)) }
    func draw(_ a: Art, _ n: Int) async -> UIImage? {
        if let i = ready(a, n) { return i }
        // Dragging a slider asks for many pictures. Those nobody waits for any more are skipped.
        let gone = Gone()
        return await withTaskCancellationHandler { await withCheckedContinuation { c in
            queue.async {
                if gone.yes { c.resume(returning: nil); return }
                if let i = self.ready(a, n) { c.resume(returning: i); return }
                if let p = a.photo, let i = UIImage(contentsOfFile: Files.photo(p).path)?.preparingThumbnail(of: CGSize(width: n, height: n)) {
                    self.cache.setObject(i, forKey: self.key(a, n), cost: n * n * 4); c.resume(returning: i); return
                }
                let d = Data(a.render(n))
                guard let p = CGDataProvider(data: d as CFData), let cg = CGImage(width: n, height: n, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: n * 4,
                    space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipLast.rawValue),
                    provider: p, decode: nil, shouldInterpolate: true, intent: .defaultIntent) else { c.resume(returning: nil); return }
                let i = UIImage(cgImage: cg)
                self.cache.setObject(i, forKey: self.key(a, n), cost: n * n * 4)
                c.resume(returning: i)
            }
        } } onCancel: { gone.yes = true }
    }
    private final class Gone: @unchecked Sendable { var yes = false }
}

struct ArtCover: View {
    let art: Art?
    var radius: CGFloat = 12
    /// Roughly how large it is shown, in points. Decides how finely it is drawn.
    var side: CGFloat = 180
    @State private var image: UIImage?

    private var pixels: Int { side <= 60 ? 120 : side <= 200 ? 360 : 600 }
    var body: some View {
        let shown = art.flatMap { Gallery.shared.ready($0, pixels) ?? Gallery.shared.ready($0, 360) } ?? image
        Color.raised.aspectRatio(1, contentMode: .fit)
            .overlay { if let shown { Image(uiImage: shown).resizable().interpolation(.high).scaledToFill() } }
            .overlay { if let i = art?.icon { GeometryReader { g in Glyph(i, g.size.width * 0.3, fill: true).foregroundStyle(.white).shadow(color: .black.opacity(0.28), radius: g.size.width * 0.05).frame(width: g.size.width, height: g.size.height) } } }
            .clipShape(RoundedRectangle(cornerRadius: radius, style: .continuous))
            .task(id: art) { if let art, let i = await Gallery.shared.draw(art, pixels), !Task.isCancelled { image = i } }
            .accessibilityHidden(true)
    }
}

extension Art {
    static let favorites = Art(seed: 2027, mood: "energy", shape: .halo, colors: ["#FF2D55", "#FF9A7B", "#8E1F6B"], dark: 0.3, glow: 0.6, flow: 0.4, icon: "heart")
    static let icons = ["heart", "star", "moon", "sun", "headphones", "microphone", "mood-smile", "drop", "diamond", "cup", "car", "bed-single", "book", "bulb-on", "joystick", "trophy", "gift", "globe", "anchor", "camera"]
}

/// Changes a playlist's cover. Every control shows its effect at once.
struct ArtEditor: View {
    @Environment(Library.self) private var library
    @Environment(\.dismiss) private var dismiss
    let playlist: Playlist
    @State private var art: Art
    @State private var fine = false
    @State private var pick: PhotosPickerItem?
    @State private var note: String?

    init(playlist: Playlist) { self.playlist = playlist; _art = State(initialValue: playlist.art ?? .make()) }

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Button("Cancel") { dismiss() }.font(.keeps(17)).frame(minHeight: 44)
                Spacer()
                Text("Cover").font(.keeps(17, .bold))
                Spacer()
                Button("Done") { library.setArt(playlist.id, art); dismiss() }.font(.keeps(17, .bold)).frame(minHeight: 44)
            }.padding(.horizontal, 20).padding(.top, 12)
            ArtCover(art: art, radius: 18, side: 200).frame(width: 220).padding(.vertical, 10)
                .accessibilityHidden(false).accessibilityLabel(art.photo == nil ? "Cover, \(art.shape.name)" : "Cover, your photo").accessibilityIdentifier("cover")
            HStack(spacing: 10) {
                Button { UIImpactFeedbackGenerator(style: .light).impactOccurred(); renew() } label: { HStack(spacing: 8) { Glyph("refresh", 17); Text("New one") } }.buttonStyle(Pill(strong: true))
                PhotosPicker(selection: $pick, matching: .images) { HStack(spacing: 8) { Glyph("image", 17); Text("Your photo") } }.buttonStyle(Pill())
            }.padding(.bottom, 14)
            if let note { Text(note).font(.keeps(14)).foregroundStyle(Color.soft).padding(.bottom, 8) }
            ScrollView(showsIndicators: false) {
                VStack(alignment: .leading, spacing: 0) {
                    if art.photo == nil { drawing }
                    label("Icon")
                    LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 10), count: 7), spacing: 10) {
                        icon(nil)
                        ForEach(Art.icons, id: \.self) { icon($0) }
                    }.padding(.horizontal, 20)
                }.padding(.bottom, 30)
            }
        }
        .foregroundStyle(Color.ink).background(Color.ground).presentationBackground(Color.ground).interactiveDismissDisabled(art != playlist.art)
        .onChange(of: pick) { _, p in if let p { Task { await use(p) } } }
    }

    @ViewBuilder private var drawing: some View {
                    label("Color")
                    strip {
                        ForEach(Art.tints, id: \.0) { name, hex in
                            let p = Art.palette(hex), on = art.colors == p
                            Button { art.colors = p } label: {
                                Circle().fill(LinearGradient(colors: [p[1], p[0], p[2]].map(Self.color), startPoint: .topLeading, endPoint: .bottomTrailing)).frame(width: 44, height: 44)
                                    .overlay { if on { Circle().stroke(Color.ink, lineWidth: 2).padding(-4) } }.frame(width: 48, height: 52)
                            }.buttonStyle(.plain).accessibilityLabel(name).accessibilityAddTraits(on ? .isSelected : [])
                        }
                        ColorPicker("Any color", selection: Binding { Self.color(art.colors[0]) } set: { if let h = Self.hex($0) { art.colors = Art.palette(h) } }, supportsOpacity: false).labelsHidden().scaleEffect(1.5).frame(width: 48, height: 52)
                    }
                    slider("Darkness", $art.dark)
                    label("Mood")
                    strip { ForEach(Art.moods, id: \.name) { m in
                        Button(m.name.capitalized) { let i = art.icon; art = .make(mood: m.name); art.icon = i }.buttonStyle(Pill(strong: art.mood == m.name))
                            .accessibilityAddTraits(art.mood == m.name ? .isSelected : [])
                    } }
                    label("Shape")
                    strip { ForEach(Art.Shape.allCases) { s in
                        Button { art.shape = s } label: {
                            VStack(spacing: 6) {
                                ArtCover(art: with(s), radius: 11, side: 60).frame(width: 66)
                                    .overlay { if art.shape == s { RoundedRectangle(cornerRadius: 14, style: .continuous).stroke(Color.ink, lineWidth: 2).padding(-4) } }
                                Text(s.name).font(.keeps(13, art.shape == s ? .bold : .regular))
                            }.padding(.vertical, 4)
                        }.buttonStyle(.plain).accessibilityAddTraits(art.shape == s ? .isSelected : [])
                    } }
                    Button { withAnimation(.snappy) { fine.toggle() } } label: { HStack { Text("Fine-tune").font(.keeps(15, .bold)); Spacer(); Glyph(fine ? "up" : "down", 14).foregroundStyle(Color.soft) }.frame(minHeight: 44).contentShape(Rectangle()) }
                        .buttonStyle(.plain).padding(.horizontal, 20).padding(.top, 12)
                    if fine {
                    slider("Glow", $art.glow); slider("Flow", $art.flow)
                    label("Each color")
                    strip {
                        ForEach(art.colors.indices, id: \.self) { i in
                            ColorPicker("Color \(i + 1)", selection: color(i), supportsOpacity: false).labelsHidden().scaleEffect(1.35).frame(width: 48, height: 48)
                                .overlay(alignment: .topTrailing) {
                                    if art.colors.count > 2 {
                                        Button { art.colors.remove(at: i) } label: { Glyph("x-circle", 16, fill: true).foregroundStyle(Color.ink).background(Color.ground, in: Circle()).padding(5).contentShape(Rectangle()) }
                                            .buttonStyle(.plain).offset(x: 9, y: -9).accessibilityLabel("Remove color \(i + 1)")
                                    }
                                }
                        }
                        if art.colors.count < 5 {
                            Button { art.colors.append(Art.turn(art.colors[0], .random(in: 0.2...0.8))) } label: { Glyph("add", 18).frame(width: 44, height: 44).background(Color.raised, in: Circle()) }
                                .buttonStyle(.plain).accessibilityLabel("Add a color")
                        }
                    }
                    }
    }

    /// Cuts a square from the middle and keeps it in the app, so the original can be deleted.
    private func use(_ p: PhotosPickerItem) async {
        pick = nil; note = nil
        let name = "photo-\(UUID().uuidString).jpg"
        guard let d = try? await p.loadTransferable(type: Data.self), let i = UIImage(data: d) else { note = "That photo could not be opened. Try another one."; return }
        let side = min(900, i.size.width, i.size.height), k = side / min(i.size.width, i.size.height), w = i.size.width * k, h = i.size.height * k
        let f = UIGraphicsImageRendererFormat(); f.scale = 1; f.opaque = true
        let out = UIGraphicsImageRenderer(size: CGSize(width: side, height: side), format: f).jpegData(withCompressionQuality: 0.88) { _ in i.draw(in: CGRect(x: (side - w) / 2, y: (side - h) / 2, width: w, height: h)) }
        do { try out.write(to: Files.photo(name), options: .atomic); art.photo = name; art.icon = nil } catch { note = "This iPhone could not store the photo. It may be full." }
    }

    /// A different picture in the same mood, keeping the icon.
    private func renew() {
        let old = art
        // The mood's own shapes and colors vary; a second try avoids the same shape twice in a row.
        for _ in 0..<4 { art = .make(mood: Art.moods.contains { $0.name == old.mood } ? old.mood : nil); if art.shape != old.shape { break } }
        art.icon = old.icon
    }
    private func with(_ s: Art.Shape) -> Art { var a = art; a.shape = s; a.icon = nil; a.photo = nil; return a }
    private func label(_ t: String) -> some View { Text(t).font(.keeps(15, .bold)).padding(.horizontal, 20).padding(.top, 20).padding(.bottom, 8).accessibilityAddTraits(.isHeader) }
    private func strip(@ViewBuilder _ content: () -> some View) -> some View {
        ScrollView(.horizontal, showsIndicators: false) { HStack(spacing: 12, content: content).padding(.horizontal, 20).padding(.vertical, 6) }
    }
    private func slider(_ name: String, _ v: Binding<Double>) -> some View {
        HStack(spacing: 14) {
            Text(name).font(.keeps(15, .bold)).frame(width: 82, alignment: .leading)
            Slider(value: v, in: 0...1).tint(Color.accent).accessibilityLabel(name)
        }.padding(.horizontal, 20).padding(.top, 14)
    }
    private func icon(_ n: String?) -> some View {
        Button { art.icon = n } label: {
            Group { if let n { Glyph(n, 19, fill: true) } else { Text("None").font(.keeps(12, .medium)) } }
                .frame(maxWidth: .infinity, minHeight: 44)
                .foregroundStyle(art.icon == n ? Color.ground : Color.ink).background(art.icon == n ? Color.ink : Color.raised, in: RoundedRectangle(cornerRadius: 11, style: .continuous))
        }.buttonStyle(.plain).accessibilityLabel(n.map { "Icon \($0)" } ?? "No icon").accessibilityAddTraits(art.icon == n ? .isSelected : [])
    }
    private static func color(_ hex: String) -> Color { let c = Art.rgb(hex); return Color(.sRGB, red: c[0], green: c[1], blue: c[2]) }
    private static func hex(_ c: Color) -> String? {
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        guard UIColor(c).getRed(&r, green: &g, blue: &b, alpha: &a) else { return nil }
        return "#" + [r, g, b].map { String(format: "%02X", Int((min(1, max(0, $0)) * 255).rounded())) }.joined()
    }
    private func color(_ i: Int) -> Binding<Color> {
        Binding { Self.color(art.colors.indices.contains(i) ? art.colors[i] : "#000000") } set: { if art.colors.indices.contains(i), let h = Self.hex($0) { art.colors[i] = h } }
    }
}
