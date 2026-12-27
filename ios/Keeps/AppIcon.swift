import SwiftUI

/// Builds the Home Screen icon from a color and a shape, like a cover. iOS only accepts icons that came with the app,
/// so every combination is already inside, drawn by ios/Tools with the same maths.
struct AppIconView: View {
    @State private var tint = "Red"
    @State private var shape: Art.Shape?
    @State private var used = UIApplication.shared.alternateIconName
    @State private var problem: String?

    private static let seeds: [Art.Shape: UInt32] = [.orb: 12, .halo: 2027, .aurora: 41, .silk: 7, .beams: 5, .petals: 9, .bokeh: 21, .horizon: 3]
    private static func art(_ shape: Art.Shape?, _ tint: String, heart: Bool = true) -> Art {
        guard let shape else { return Art(seed: 2027, mood: "", shape: .halo, colors: ["#FF2D55", "#FF9A7B", "#8E1F6B"], dark: 0.42, glow: 0.6, flow: 0.35, icon: heart ? "heart" : nil) }
        return Art(seed: seeds[shape]!, mood: "", shape: shape, colors: Art.palette(Art.tints.first { $0.0 == tint }!.1), dark: 0.5, glow: 0.65, flow: 0.4, icon: heart ? "heart" : nil)
    }
    /// The icon in use now, for the row in Profile.
    static var current: Art { let p = (UIApplication.shared.alternateIconName ?? "").split(separator: "-").map(String.init); return p.count == 3 ? art(Art.Shape(rawValue: p[1]), p[2]) : art(nil, "") }
    private var name: String? { shape.map { "Icon-\($0.rawValue)-\(tint)" } }

    var body: some View {
        ScrollView(showsIndicators: false) {
            VStack(spacing: 0) {
                ArtCover(art: Self.art(shape, tint), radius: 40, side: 180).frame(width: 180).padding(.top, 20)
                HStack(spacing: 10) {
                    Button { UIImpactFeedbackGenerator(style: .light).impactOccurred(); shape = Art.Shape.allCases.filter { $0 != shape }.randomElement(); tint = Art.tints.filter { $0.0 != tint }.randomElement()!.0 } label: { HStack(spacing: 8) { Glyph("refresh", 17); Text("New one") } }.buttonStyle(Pill())
                    Button(used == name ? "In use" : "Use this icon", action: use).buttonStyle(Pill(strong: true)).disabled(used == name).opacity(used == name ? 0.4 : 1)
                }.padding(.vertical, 20)
                if let problem { Text(problem).font(.keeps(14)).foregroundStyle(Color.soft).padding(.horizontal, 20) }
                VStack(alignment: .leading, spacing: 0) {
                    label("Color")
                    LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 5), spacing: 14) {
                        ForEach(Art.tints, id: \.0) { n, hex in
                            let on = shape != nil && tint == n
                            Button { tint = n; if shape == nil { shape = .halo } } label: {
                                Circle().fill(LinearGradient(colors: Art.palette(hex).map(Self.color), startPoint: .topLeading, endPoint: .bottomTrailing)).frame(width: 44, height: 44)
                                    .overlay { if on { Circle().stroke(Color.ink, lineWidth: 2).padding(-4) } }.frame(maxWidth: .infinity, minHeight: 52)
                            }.buttonStyle(.plain).accessibilityLabel(n).accessibilityAddTraits(on ? .isSelected : [])
                        }
                    }
                    label("Shape")
                    LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 12), count: 4), spacing: 16) {
                        tile(nil, "Original")
                        ForEach(Art.Shape.allCases) { tile($0, $0.name) }
                    }
                }.padding(.horizontal, 20).padding(.bottom, 30)
            }
        }
        .foregroundStyle(Color.ink).background(Color.ground)
        .navigationTitle("App icon").navigationBarTitleDisplayMode(.inline)
        .onAppear { let p = (used ?? "").split(separator: "-").map(String.init); if p.count == 3 { shape = Art.Shape(rawValue: p[1]); tint = p[2] } }
    }

    private func label(_ t: String) -> some View { Text(t).font(.keeps(15, .bold)).padding(.top, 20).padding(.bottom, 12).accessibilityAddTraits(.isHeader) }
    private static func color(_ hex: String) -> Color { let c = Art.rgb(hex); return Color(.sRGB, red: c[0], green: c[1], blue: c[2]) }
    private func tile(_ s: Art.Shape?, _ name: String) -> some View {
        Button { shape = s } label: {
            VStack(spacing: 8) {
                ArtCover(art: Self.art(s, tint, heart: false), radius: 15, side: 60).frame(width: 64)
                    .overlay { if shape == s { RoundedRectangle(cornerRadius: 19, style: .continuous).stroke(Color.ink, lineWidth: 2).padding(-4) } }
                Text(name).font(.keeps(13, shape == s ? .bold : .regular))
            }.frame(maxWidth: .infinity)
        }.buttonStyle(.plain).accessibilityElement(children: .combine).accessibilityAddTraits(shape == s ? [.isButton, .isSelected] : .isButton)
    }

    private func use() {
        problem = nil
        let wanted = name
        UIApplication.shared.setAlternateIconName(wanted) { error in
            Task { @MainActor in
                if let error { problem = "iOS did not change the icon. \(error.localizedDescription)" } else { used = wanted }
            }
        }
    }
}
