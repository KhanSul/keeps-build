import SwiftUI
import UIKit

/// The color behind the big player, taken from the song's cover. The rest of the app stays plain.
struct Backdrop: View {
    @Environment(Library.self) private var library
    @Environment(Player.self) private var player
    @Environment(\.colorScheme) private var scheme
    @AppStorage("coverColor") private var on = true
    /// The strip behind the clock, in the color the page starts with.
    var top = false

    var body: some View {
        let _ = library.coverRound   // looks again when a cover arrives
        let tint = on && !Theme.shared.pink ? player.current.flatMap { Covers.tint($0) } : nil
        ZStack {
            if top { Color.ground } else { Ground() }
            if let tint {
                let first = tint.color(scheme, 1)
                if top { first } else { LinearGradient(stops: [.init(color: first, location: 0), .init(color: tint.color(scheme, 0), location: 0.55)], startPoint: .top, endPoint: .bottom) }
            }
        }
        .animation(.easeInOut(duration: 0.6), value: tint)
        .ignoresSafeArea()
    }
}

struct Tint: Equatable {
    var hue: Double, strength: Double

    /// `depth` 0 is for behind text, 1 for behind the large cover.
    func color(_ scheme: ColorScheme, _ depth: Double) -> Color {
        scheme == .dark ? Color(hue: hue, saturation: strength * 0.72, brightness: 0.17 + 0.23 * depth)
            : Color(hue: hue, saturation: strength * (0.15 + 0.27 * depth), brightness: 0.985 - 0.03 * depth)
    }

    /// The hue that fills most of the picture, vivid parts counting more. A gray picture gives a gray page.
    init?(_ image: UIImage) {
        let n = 16
        var px = [UInt8](repeating: 0, count: n * n * 4)
        guard let cg = image.cgImage, let c = CGContext(data: &px, width: n, height: n, bitsPerComponent: 8, bytesPerRow: n * 4, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return nil }
        c.interpolationQuality = .medium
        c.draw(cg, in: CGRect(x: 0, y: 0, width: n, height: n))
        guard let data = c.data?.assumingMemoryBound(to: UInt8.self) else { return nil }
        var bins = [(x: Double, y: Double, w: Double)](repeating: (0, 0, 0), count: 12)
        for i in 0..<n * n {
            var h: CGFloat = 0, s: CGFloat = 0, b: CGFloat = 0
            UIColor(red: CGFloat(data[i * 4]) / 255, green: CGFloat(data[i * 4 + 1]) / 255, blue: CGFloat(data[i * 4 + 2]) / 255, alpha: 1).getHue(&h, saturation: &s, brightness: &b, alpha: nil)
            let w = Double(s * b), a = Double(h) * 2 * .pi, k = min(11, Int(h * 12))
            bins[k].x += cos(a) * w; bins[k].y += sin(a) * w; bins[k].w += w
        }
        let best = bins.max { $0.w < $1.w }!, turn = atan2(best.y, best.x) / (2 * .pi)
        hue = turn < 0 ? turn + 1 : turn
        strength = min(1, bins.reduce(0) { $0 + $1.w } / Double(n * n) * 3.2)
    }
}
