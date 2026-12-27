import Foundation

/// A playlist cover: abstract light, drawn from these settings and nothing else, so a cover is only a few numbers to store.
/// The same drawing exists in JavaScript for the preview (art.js). `ios/Checks` proves that both give the same picture.
struct Art: Codable, Hashable, Sendable {
    var seed: UInt32
    var mood: String
    var shape: Shape
    var colors: [String]
    var dark: Double
    var glow: Double
    var flow: Double
    var icon: String?
    /// A picture of the person's own, shown in place of the drawing.
    var photo: String?

    enum Shape: String, Codable, CaseIterable, Sendable, Identifiable {
        case orb, halo, aurora, silk, beams, petals, bokeh, horizon
        var id: String { rawValue }
        var name: String { self == .bokeh ? "Lights" : rawValue.capitalized }
    }
    struct Mood { var name: String, shapes: [Shape], colors: [[String]], dark: Double, glow: Double, flow: Double }
    static let moods: [Mood] = [
        Mood(name: "calm", shapes: [.silk, .orb, .horizon], colors: [["#7FB7C9", "#C9DDD8", "#4A6FA5"], ["#9DB8A6", "#E3E2C8", "#5B8A8F"], ["#A8C5DA", "#F1E9DC", "#6F8FAF"]], dark: 0.25, glow: 0.45, flow: 0.35),
        Mood(name: "evening", shapes: [.horizon, .aurora, .orb], colors: [["#FF7A45", "#FFC38B", "#6B2F6E"], ["#E8543F", "#F7B267", "#2B3A78"], ["#F2836B", "#FFD6A0", "#40336B"]], dark: 0.4, glow: 0.55, flow: 0.4),
        Mood(name: "night", shapes: [.halo, .bokeh, .orb], colors: [["#4C6FFF", "#A9C1FF", "#1B1F5E"], ["#6A5CFF", "#C2B5FF", "#0F4C75"], ["#2FA4C7", "#BFE9F2", "#1A2350"]], dark: 0.65, glow: 0.6, flow: 0.3),
        Mood(name: "energy", shapes: [.beams, .petals, .silk], colors: [["#FF2E4C", "#FFB800", "#FF6B00"], ["#F4275E", "#FFE14D", "#7A1FFF"], ["#00C2A8", "#F5FF7A", "#0066FF"]], dark: 0.15, glow: 0.85, flow: 0.75),
        Mood(name: "dream", shapes: [.aurora, .petals, .bokeh], colors: [["#F2A7C3", "#B9A7F2", "#7CC6E8"], ["#E7A6E0", "#FFD9C2", "#6D8DF0"], ["#A5E3D3", "#D9C8FF", "#F0A3B8"]], dark: 0.2, glow: 0.6, flow: 0.7),
        Mood(name: "rain", shapes: [.aurora, .bokeh, .silk], colors: [["#6D8A9C", "#C4D3DA", "#2F4B5C"], ["#4F7F86", "#B4CFC9", "#26354A"], ["#7C86A8", "#CDD2E4", "#333B5A"]], dark: 0.5, glow: 0.4, flow: 0.5),
    ]

    /// A new cover. The same seed and mood always give the same one.
    static func make(seed: UInt32 = .random(in: 1...999_999_999), mood: String? = nil) -> Art {
        var r = Chance(seed)
        let m = moods.first { $0.name == mood } ?? moods[Int(r.next() * Double(moods.count))]
        let shape = m.shapes[Int(r.next() * Double(m.shapes.count))], palette = m.colors[Int(r.next() * Double(m.colors.count))], d = (r.next() - 0.5) * 0.14
        return Art(seed: seed, mood: m.name, shape: shape, colors: palette.map { turn($0, d) }, dark: m.dark, glow: m.glow, flow: m.flow)
    }

    struct Chance {
        private var a: UInt32
        init(_ seed: UInt32) { a = seed }
        mutating func next() -> Double {
            a = a &+ 0x6D2B79F5
            var t = (a ^ (a >> 15)) &* (a | 1)
            t ^= t &+ ((t ^ (t >> 7)) &* (t | 61))
            return Double(t ^ (t >> 14)) / 4294967296
        }
    }

    static func rgb(_ hex: String) -> [Double] {
        let v = UInt32(hex.dropFirst(), radix: 16) ?? 0
        return [16, 8, 0].map { Double(v >> UInt32($0) & 255) / 255 }
    }

    /// Turns a colour around the wheel, so the same palette never repeats exactly.
    static func turn(_ hex: String, _ d: Double) -> String {
        let c = rgb(hex), hi = c.max()!, lo = c.min()!, span = hi - lo
        var h = 0.0
        if span > 0 {
            if hi == c[0] { h = ((c[1] - c[2]) / span + 6).truncatingRemainder(dividingBy: 6) }
            else if hi == c[1] { h = (c[2] - c[0]) / span + 2 } else { h = (c[0] - c[1]) / span + 4 }
        }
        h = (h / 6 + d + 1).truncatingRemainder(dividingBy: 1)
        let s = hi > 0 ? span / hi : 0
        let parts: [String] = [5.0, 3.0, 1.0].map { (n: Double) -> String in
            let k: Double = (n + h * 6).truncatingRemainder(dividingBy: 6)
            let v: Double = hi - hi * s * max(0, min(k, 4 - k, 1))
            return String(format: "%02X", Int((v * 255 + 0.5).rounded(.down)))
        }
        return "#" + parts.joined()
    }

    /// Colours for the whole cover from a single one: itself, a pale neighbour and a deep one.
    static func palette(_ hex: String) -> [String] {
        let c = rgb(hex), hi = c.max()!, span = hi - c.min()!, s = hi > 0 ? span / hi : 0
        func soften(_ hex: String, _ k: Double, _ to: Double) -> String { "#" + rgb(hex).map { String(format: "%02X", Int((min(1, max(0, $0 * (1 - k) + to * k)) * 255).rounded())) }.joined() }
        return [hex, soften(turn(hex, s > 0 ? 0.045 : 0), 0.55, 1), soften(turn(hex, s > 0 ? -0.05 : 0), 0.6, 0)]
    }
    static let tints = [("Red", "#F23B4B"), ("Orange", "#FF8A3D"), ("Gold", "#EDB430"), ("Green", "#3FAE77"), ("Teal", "#2FB3B0"), ("Blue", "#3F7BFF"), ("Purple", "#8B5CF6"), ("Pink", "#F0609E"), ("Gray", "#9A9AA3")]

    /// The picture as RGBA bytes, n by n.
    func render(_ n: Int) -> [UInt8] {
        let T = Double.pi * 2
        var r = Chance(seed ^ 0x9E3779B9)
        let R = (0..<40).map { _ in r.next() }
        let c: [[Double]] = colors.map { hex in Self.rgb(hex).map { pow($0, 2.2) } }, K = c.count
        guard K > 0 else { return [UInt8](repeating: 0, count: n * n * 4) }
        let cr = c.map { SIMD3($0[0], $0[1], $0[2]) }
        let expo: Double = (0.55 + 1.9 * glow) * (1 - 0.72 * dark)
        let bends: [Shape: Double] = [.orb: 0.22, .horizon: 0.8, .petals: 0.55, .halo: 0.7], f: Double = flow * (bends[shape] ?? 1)
        let ca = cos((R[0] - 0.5) * 1.1), sa = sin((R[0] - 0.5) * 1.1)
        func G(_ v: Double, _ w: Double) -> Double { exp(-(v * v) / (w * w)) }
        func ss(_ a: Double, _ b: Double, _ v: Double) -> Double { let t = min(1, max(0, (v - a) / (b - a))); return t * t * (3 - 2 * t) }

        /// The light arriving at one point, before exposure. u and v run from -1 to 1.
        func light(_ u: Double, _ v: Double) -> SIMD3<Double> {
            var x: Double = u * ca - v * sa, y: Double = u * sa + v * ca
            let x0 = x, y0 = y
            // The bend that makes everything look alive. Kept in small steps, or the compiler gives up on it.
            let b1: Double = R[1] * T + 0.9 * sin(1.4 * x0 + R[2] * T)
            let b2: Double = 3.7 * y0 + 2.3 * x0 + R[3] * T
            let b3: Double = R[4] * T + 0.8 * sin(1.6 * y0 + R[5] * T)
            let b4: Double = 3.3 * x0 - 2.6 * y0 + R[6] * T
            x += f * (0.30 * sin(1.9 * y0 + b1) + 0.12 * sin(b2))
            y += f * (0.26 * sin(1.7 * x0 + b3) + 0.10 * sin(b4))
            var L = SIMD3<Double>(repeating: 0)
            func add(_ place: Double, _ I: Double) {
                let t: Double = (place - place.rounded(.down)) * Double(K)
                let a = Int(t), w: Double = t - Double(a)
                let from: SIMD3<Double> = cr[a % K] * (1 - w), to: SIMD3<Double> = cr[(a + 1) % K] * w
                L += (from + to) * I
            }
            switch shape {
            case .orb:
                let dx: Double = x - (R[7] - 0.5) * 0.35, dy: Double = y - (R[8] - 0.5) * 0.35, rad: Double = 0.52 + 0.16 * R[9]
                let d: Double = hypot(dx, dy), an: Double = R[10] * T
                let q: Double = (dx * cos(an) + dy * sin(an)) / rad
                let z: Double = max(0, 1 - d * d / (rad * rad)).squareRoot(), side: Double = ss(-0.7, 1, q)
                let o: Double = max(0, d - rad), inn: Double = 1 - ss(rad - 0.012, rad + 0.012, d)
                let rim: Double = 0.45 * pow(1 - z, 2.2) * (0.12 + side), body: Double = 0.30 * side * side * side
                add(0.05 + 0.3 * q, inn * (0.06 + rim + body))
                add(0.6 + 0.2 * q, inn * 1.25 * pow(1 - z, 5) * side)
                let near: Double = 0.95 * exp(-o * 9), far: Double = 0.34 * exp(-o * 2.1), lit: Double = 0.06 + 0.94 * side * side
                add(0.33 + 0.25 * q, (1 - inn) * (near + far) * lit)
                add(0.66, 0.07 * exp(-d * 0.9))
            case .halo:
                let cx: Double = (R[7] - 0.5) * 0.3, cy: Double = (R[8] - 0.5) * 0.3
                for k in 0..<3 {
                    let kd = Double(k)
                    let dx: Double = x - cx - (R[9 + k] - 0.5) * 0.22, dy: Double = y - cy - (R[12 + k] - 0.5) * 0.22, a: Double = atan2(dy, dx)
                    let ring: Double = 0.34 + 0.17 * kd + 0.06 * R[15 + k], e: Double = hypot(dx, dy) - ring
                    let turn: Double = 0.5 + 0.5 * cos(a - R[18 + k] * T), m: Double = 0.35 + 0.65 * pow(turn, 1.5)
                    let line: Double = 1.1 * G(e, 0.022 + 0.02 * kd), glow: Double = 0.55 * exp(-abs(e) * (e < 0 ? 4.5 : 9))
                    add(kd * 0.33 + 0.12 * cos(a), m * (line + glow))
                }
                add(0.8, 0.07)
            case .aurora:
                for k in 0..<4 {
                    let kd = Double(k)
                    let b1: Double = 0.62 - 0.36 * kd + 0.2 * (R[7 + k] - 0.5)
                    let w2: Double = x * (1.3 + R[11 + k] * 1.4) + R[15 + k] * T, w3: Double = x * (3 + 2 * R[19 + k]) + R[23 + k] * T
                    let t: Double = b1 + 0.22 * sin(w2) + 0.09 * sin(w3) - y
                    let w4: Double = x * (9 + 8 * R[27 + k]) + R[31 + k] * T, w5: Double = 2 * sin(x * 3.1 + kd) + t * 1.2
                    let st: Double = 0.55 + 0.45 * sin(w4 + w5)
                    var I: Double = exp(t * 15)
                    if t > 0 { let fade: Double = exp(-t * (2.1 + 1.3 * R[11 + k])); I = fade * (0.45 + 0.55 * st * exp(-t * 0.8)) }
                    add(0.1 + kd * 0.27 + t * 0.35, I * 0.62)
                }
            case .silk:
                let w: Double = 1.5 + 1.1 * R[7]
                let g1: Double = 0.38 * sin(1.7 * y - 1.1 * x + R[8] * T), g2: Double = 0.16 * sin(3.9 * x + 1.3 * y + R[9] * T)
                let g: Double = x * 0.8 + y * 0.6 + g1 + g2, ph: Double = g * w * T * 0.62 + R[10] * T
                let fold: Double = ph * 2.07 + 2.2 * sin(1.3 * x - 0.8 * y + R[11] * T)
                let h: Double = sin(ph) + 0.38 * sin(fold), lit: Double = ss(-1.5, 1.75, cos(ph) + 0.79 * cos(fold)), q: Double = 0.5 + 0.36 * h
                add(0.08 + 0.30 * q, 0.05 + 0.42 * lit * lit)
                add(0.40 + 0.22 * q, 0.62 * pow(lit, 4) * (0.35 + 0.65 * q))
                add(0.72, pow(lit, 16) * (0.3 + 0.7 * q))
            case .beams:
                let an: Double = R[7] * T, cn: Double = cos(an), sn: Double = sin(an), dx: Double = x - cn * 1.25, dy: Double = y - sn * 1.25
                let d: Double = hypot(dx, dy), across: Double = dy * cn - dx * sn, along: Double = dx * cn + dy * sn, a: Double = atan2(-across, -along)
                for k in 0..<7 {
                    let kd = Double(k), q: Double = (R[8 + k] - 0.5) * 1.7, w: Double = 0.025 + 0.10 * R[15 + k] * R[15 + k] + 0.02
                    let ray: Double = G(a - q, w) + 0.25 * G(a - q, w * 3.5), power: Double = 0.35 + 0.65 * R[22 + k]
                    add(kd * 0.21 + 0.1 * d, power * ray * exp(-d * 0.42) * 1.15)
                }
                add(0.33, 0.95 * exp(-d * 2.6)); add(0, 0.10)
            case .petals:
                let N = 5 + Int(R[7] * 4), dx: Double = x - (R[8] - 0.5) * 0.3, dy: Double = y - (R[9] - 0.5) * 0.3
                for k in 0..<N {
                    let kn: Double = Double(k) / Double(N), a: Double = (Double(k) + R[10]) / Double(N) * T
                    let px: Double = dx * cos(a) + dy * sin(a), py: Double = dy * cos(a) - dx * sin(a)
                    let wide: Double = 0.21 + 0.09 * R[11], e: Double = hypot((px - 0.44) / 0.50, py / wide) - 1, k1: Double = 1 - ss(-0.03, 0.03, e)
                    let edge: Double = 0.48 * exp(min(0, e) * 6) * (0.3 + 0.7 * ss(-0.1, 0.9, px))
                    add(kn * 0.8 + 0.35 * px, k1 * (0.10 + edge))
                    add(kn * 0.8, (1 - k1) * 0.36 * exp(-max(0, e) * 8))
                }
                add(0.5, 0.85 * exp(-hypot(dx, dy) * 6)); add(0.75, 0.05)
            case .bokeh:
                let sx: Double = x0 + f * 0.25 * (x - x0), sy: Double = y0 + f * 0.25 * (y - y0)
                for k in 0..<11 {
                    let hx: Double = R[7 + k] * 7.13, hy: Double = R[18 + k] * 5.71
                    let px: Double = (hx - hx.rounded(.down) - 0.5) * 2.1, py: Double = (hy - hy.rounded(.down) - 0.5) * 2.1
                    let rr: Double = 0.10 + 0.34 * R[7 + k] * R[29 + k % 10], d: Double = hypot(sx - px, sy - py), e: Double = 0.015 + 0.10 * R[28 - k % 9]
                    let disc: Double = (1 - ss(rr - e, rr + e, d)) * (0.40 + 0.45 * ss(0, rr, d)), around: Double = 0.28 * exp(-max(0, d - rr) * 5)
                    add(Double(k) * 0.19, (0.25 + 0.6 * R[18 + k]) * (disc + around))
                }
                add(0.8 + 0.15 * y, 0.08)
            case .horizon:
                let hy: Double = 0.18 + 0.22 * (R[7] - 0.5), cx: Double = (R[8] - 0.5) * 0.5, t: Double = v + 0.10 * u * (R[0] - 0.5) - hy
                let rad: Double = 0.34 + 0.16 * R[9], d: Double = hypot(u - cx, t + 0.26 * (R[10] - 0.35))
                if t < 0 {
                    let disc: Double = 1 - ss(rad - 0.03, rad + 0.02, d), shade: Double = 0.55 + 0.45 * ss(-rad, 0.1, t + rad * 0.4)
                    add(0.34 + 0.18 * t, 0.95 * disc * shade)
                    add(0.02 - 0.3 * t, 0.55 * exp(-max(0, d - rad) * 2.3)); add(0.66, 0.28 * exp(t * 1.1))
                } else {
                    let w: Double = rad * (0.75 + 1.1 * t), swell: Double = 3 * sin(x * 2.2 + t * 7 + R[11] * T)
                    let rip: Double = 0.5 + 0.5 * sin(t * (46 - 20 * t) + swell), path: Double = G(u - cx + 0.12 * (x - x0), w)
                    add(0.2 + 0.3 * t, path * (0.30 + 0.8 * rip * rip) * exp(-t * 1.5)); add(0.66, 0.10 * exp(-t * 1.1))
                }
                add(0.3, 0.55 * G(t, 0.010) * G(u - cx, 0.8))
            }
            return L
        }

        // The grain runs in reading order, so it is drawn up front and the rows can be worked on side by side.
        var grain = Chance(seed &+ 7)
        let noise = (0..<n * n).map { _ in Float(grain.next() - 0.5) * 0.022 }
        let ground: Double = 0.10 * (1 - dark), base: SIMD3<Double> = cr[K - 1] * ground + SIMD3<Double>(repeating: 0.004)
        var out = [UInt8](repeating: 255, count: n * n * 4)
        out.withUnsafeMutableBufferPointer { p in
            nonisolated(unsafe) let p = p
            DispatchQueue.concurrentPerform(iterations: n) { j in
                let v = (Double(j) + 0.5) / Double(n) * 2 - 1
                for i in 0..<n {
                    let u: Double = (Double(i) + 0.5) / Double(n) * 2 - 1
                    let L: SIMD3<Double> = light(u, v), white: Double = max(0, L.max() - 0.75) * 0.35
                    let edge: Double = 1 - 0.14 * (u * u + v * v), k: Double = expo * edge * 1.9, g = Double(noise[j * n + i])
                    for q in 0..<3 {
                        let sum: Double = L[q] + white + base[q], e: Double = 1 - exp(-sum * k)
                        let value: Double = (pow(e, 1 / 2.2) + g) * 255
                        p[(j * n + i) * 4 + q] = UInt8(min(255, max(0, value.rounded())))
                    }
                }
            }
        }
        return out
    }
}
