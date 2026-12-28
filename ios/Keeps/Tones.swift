import Foundation

// The headphone curves come from AutoEq (https://github.com/jaakkopasanen/AutoEq), measured by crinacle, Rtings and oratory1990.
// MIT License. Copyright (c) 2018-2022 Jaakko Pasanen
// Permission is hereby granted, free of charge, to any person obtaining a copy of this software and associated documentation
// files (the "Software"), to deal in the Software without restriction, including without limitation the rights to use, copy,
// modify, merge, publish, distribute, sublicense, and/or sell copies of the Software, and to permit persons to whom the Software
// is furnished to do so, subject to the following conditions: The above copyright notice and this permission notice shall be
// included in all copies or substantial portions of the Software. THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY
// KIND, EXPRESS OR IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY, FITNESS FOR A PARTICULAR PURPOSE
// AND NONINFRINGEMENT. IN NO EVENT SHALL THE AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER LIABILITY,
// WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM, OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR
// OTHER DEALINGS IN THE SOFTWARE.

/// The numbers behind the sound settings: curves, headphones and genres. No audio here, so ios/Checks can test it.
enum Tones {
    struct Band { enum Kind { case peak, low, high }; var kind: Kind; var hz: Double; var db: Double; var q: Double }

    /// Where the ten sliders sit.
    static let hz: [Double] = [32, 64, 125, 250, 500, 1000, 2000, 4000, 8000, 16000]
    static let flat = [Double](repeating: 0, count: 10)
    /// Taste, not science.
    static let presets: [(id: String, name: String, gains: [Double])] = [
        ("bass", "Bass", [6, 5, 4, 2, 0, 0, 0, 0, 0, 0]),
        ("rock", "Rock", [4, 3, 2, 0, -1, -1, 1, 3, 4, 4]),
        ("hiphop", "Hip-hop", [5, 4, 3, 1, -1, -1, 0, 1, 2, 2]),
        ("electronic", "Electronic", [4, 4, 2, 0, -2, 0, 1, 2, 3, 4]),
        ("phonk", "Phonk", [5, 6, 4, 1, -2, -2, 0, 2, 1, 0]),
        ("pop", "Pop", [-1, 0, 1, 2, 3, 3, 2, 1, 0, -1]),
        ("acoustic", "Acoustic", [2, 2, 1, 1, 1, 1, 2, 2, 2, 1]),
        ("voice", "Voice", [-6, -4, -2, -1, 1, 3, 4, 3, 1, -1]),
        ("late", "Late night", [-4, -3, -1, 0, 1, 2, 2, 0, -2, -3]),
    ]
    static func gains(_ id: String) -> [Double] { presets.first { $0.id == id }?.gains ?? flat }
    static func bands(_ gains: [Double]) -> [Band] { zip(hz, gains).map { Band(kind: .peak, hz: $0.0, db: $0.1, q: 1.41) } }

    private static func at(_ hz: Double, _ db: Double, _ q: Double) -> Band { Band(kind: .peak, hz: hz, db: db, q: q) }
    private static func low(_ db: Double) -> Band { Band(kind: .low, hz: 105, db: db, q: 0.7) }
    private static func high(_ db: Double) -> Band { Band(kind: .high, hz: 10000, db: db, q: 0.7) }

    static let models: [(id: String, name: String, bands: [Band])] = [
        // crinacle, 711 rig, noise cancelling on
        ("airpodspro2", "AirPods Pro 2", [low(0.5), at(427, -2.6, 0.8), at(3647, 2.3, 0.77), at(9516, 2.8, 3.44), at(76, 1.9, 1.34), high(-1.8), at(5938, 2.6, 1.27), at(6486, -6.3, 5.92), at(1172, 1.1, 5.05), at(3326, -1.9, 4.4)]),
        // Rtings, B&K 5128
        ("airpods3", "AirPods 3", [low(6.9), at(1838, -3.9, 2.08), at(3879, 2.5, 2.13), at(64, -5, 0.96), at(43, 2.7, 3.38), high(5.5), at(9961, 2.4, 1.61), at(6052, -2.7, 3.91), at(724, 1.9, 2.8), at(420, -0.6, 1.89)]),
        // Rtings, B&K 5128
        ("airpods4", "AirPods 4", [low(11.4), at(4622, 6, 1.39), at(49, -11.7, 0.39), at(1277, -2.6, 0.86), at(3036, 4.1, 2.43), high(-1.9), at(354, -1.4, 1.5), at(176, 1.5, 2.04), at(618, 1, 2.35), at(106, -0.9, 2.47)]),
        // Rtings, B&K 5128
        ("airpods4anc", "AirPods 4 with noise cancelling", [low(12.7), at(49, -13.2, 0.44), at(3573, 6, 1.4), at(1318, -2.8, 1.16), at(5138, 3.2, 2.82), high(-2), at(166, 1.2, 3.49), at(100, -0.7, 2.5), at(438, -0.8, 2.38), at(654, 0.6, 2.93)]),
        // oratory1990
        ("airpodsmax", "AirPods Max", [low(-3), at(7273, 3.6, 2.41), at(218, -2.9, 1.41), at(1031, -3.2, 0.99), at(3185, 3.1, 0.56), high(-5.5), at(9508, 2.7, 2.2), at(66, 0.6, 1.65), at(4045, 2.1, 5.82), at(4834, -1.8, 6)]),
    ]
    /// A headphone curve, made gentler when it would boost by more than 6 dB.
    static func headphones(_ id: String) -> [Band] {
        guard let m = models.first(where: { $0.id == id }) else { return [] }
        let top = peak(m.bands)
        guard top > 6 else { return m.bands }
        return m.bands.map { b -> Band in var c = b; c.db *= 6 / top; return c }
    }

    /// How much all the bands together change the level at one frequency, in dB. The usual biquad formulas.
    static func response(_ bands: [Band], at f: Double) -> Double {
        let rate = 48000.0, w = 2 * Double.pi * f / rate
        let c1: Double = cos(w), c2: Double = cos(2 * w), s1: Double = sin(w), s2: Double = sin(2 * w)
        func size(_ x: Double, _ y: Double, _ z: Double) -> Double {
            let re: Double = x + y * c1 + z * c2
            let im: Double = y * s1 + z * s2
            return re * re + im * im
        }
        var sum = 0.0
        for band in bands {
            let a = pow(10, band.db / 40), w0 = 2 * Double.pi * band.hz / rate, c = cos(w0)
            let alpha = sin(w0) / (2 * band.q), s = 2 * a.squareRoot() * alpha
            let more = a + 1, less = a - 1
            let top: Double, bottom: Double
            switch band.kind {
            case .peak:
                top = size(1 + alpha * a, -2 * c, 1 - alpha * a)
                bottom = size(1 + alpha / a, -2 * c, 1 - alpha / a)
            case .low:
                top = size(a * (more - less * c + s), 2 * a * (less - more * c), a * (more - less * c - s))
                bottom = size(more + less * c + s, -2 * (less + more * c), more + less * c - s)
            case .high:
                top = size(a * (more + less * c + s), -2 * a * (less + more * c), a * (more + less * c - s))
                bottom = size(more - less * c + s, 2 * (less - more * c), more - less * c - s)
            }
            sum += 10 * log10(top / bottom)
        }
        return sum
    }
    /// The largest boost anywhere from 20 Hz to 20 kHz.
    static func peak(_ bands: [Band]) -> Double {
        let spread = (0..<100).map { 20 * pow(1000, Double($0) / 99) }
        return (spread + bands.map(\.hz)).map { response(bands, at: $0) }.max() ?? 0
    }
    /// Turns the whole song down by the largest boost, so nothing clips.
    static func preamp(_ bands: [Band]) -> Double { min(0, -peak(bands)) }

    /// What a title or artist gives away by itself.
    static func preset(words: String) -> String? {
        words.range(of: #"\b(montagem|phonk|automotivo|mandel[aã]o|mtg|bruxaria)\b"#, options: [.regularExpression, .caseInsensitive]) == nil ? nil : "phonk"
    }
    /// The preset for a genre as Apple names it.
    static func preset(genre: String) -> String {
        let g = genre.lowercased()
        let kinds: [(String, [String])] = [
            ("phonk", ["phonk", "baile", "carioca"]), ("hiphop", ["hip-hop", "hip hop", "rap"]), ("rock", ["rock", "metal", "punk", "alternative"]),
            ("electronic", ["electro", "dance", "house", "techno", "dubstep"]), ("pop", ["pop"]),
            ("acoustic", ["acoustic", "folk", "songwriter", "country", "jazz", "blues", "classical"]), ("voice", ["spoken", "podcast", "speech"]),
        ]
        return kinds.first { $0.1.contains { g.contains($0) } }?.0 ?? "flat"
    }
}

/// The sound that shakes water out of a speaker: a deep hum the small speaker moves widest at, with sweeps between.
enum Water {
    static let seconds = 30
    /// Pitch and loudness at a moment.
    static func tone(_ t: Double) -> (hz: Double, level: Double) {
        let turn = t.truncatingRemainder(dividingBy: 5)
        if turn < 3.4 { return (165, 0.95) }
        if turn < 3.5 || turn >= 4.9 { return (165, 0) }
        return (120 + 180 * (turn - 3.5) / 1.4, 0.95)
    }
}

/// Which note a place on the finger pad plays. Five tones to the octave, so nothing sounds wrong.
enum Pad {
    static let notes = 15
    static func hz(_ x: Double) -> Double {
        let n = min(notes - 1, max(0, Int(x * Double(notes)))), steps = [0, 3, 5, 7, 10]
        return 220 * pow(2, Double(steps[n % 5] + 12 * (n / 5)) / 12)
    }
}
