import Foundation

/// YouTube's own streaming list of a video: its sound, and its picture in several sizes. The same list Safari plays from.
/// Unlike the download links, it also works in sessions that YouTube gives only the first megabyte.
struct Manifest: Sendable {
    private struct Sound { var group: String; var line: String; var url: String }
    private struct Picture { var height: Int; var rate: Int; var group: String; var lines: String }
    private var sounds: [Sound] = []
    private var pictures: [Picture] = []
    /// There are dubbed versions too, and iOS would pick one in the language of the iPhone.
    private var dubbed = false

    init?(_ text: String) {
        func part(_ s: String, _ pattern: String) -> String? {
            guard let re = try? NSRegularExpression(pattern: pattern), let m = re.firstMatch(in: s, range: NSRange(s.startIndex..., in: s)), let r = Range(m.range(at: 1), in: s) else { return nil }
            return String(s[r])
        }
        let lines = text.split(whereSeparator: \.isNewline).map(String.init)
        for (i, l) in lines.enumerated() {
            if l.hasPrefix("#EXT-X-MEDIA:"), l.contains("TYPE=AUDIO"), let g = part(l, #"GROUP-ID="([^"]+)""#), let u = part(l, #"URI="([^"]+)""#) {
                let new = Sound(group: g, line: l.replacingOccurrences(of: "DEFAULT=NO", with: "DEFAULT=YES"), url: u)
                guard let old = sounds.firstIndex(where: { $0.group == g }) else { sounds.append(new); continue }
                dubbed = true
                if (part(l, #"NAME="([^"]+)""#) ?? "").contains("original") { sounds[old] = new }
            } else if l.hasPrefix("#EXT-X-STREAM-INF:"), i + 1 < lines.count, l.contains("avc1"), let g = part(l, #"AUDIO="([^"]+)""#),
                      let w = part(l, #"RESOLUTION=(\d+)x"#).flatMap(Int.init), let h = part(l, #"RESOLUTION=\d+x(\d+)"#).flatMap(Int.init) {
                let line = l.replacingOccurrences(of: #",?SUBTITLES="[^"]*""#, with: "", options: .regularExpression)
                pictures.append(Picture(height: Self.size(w, h), rate: part(l, #"[:,]BANDWIDTH=(\d+)"#).flatMap(Int.init) ?? 0, group: g, lines: line + "\n" + lines[i + 1]))
            }
        }
        if sounds.isEmpty { return nil }
    }

    /// 1080 for 1920x1080, and also for the wide 1920x800 and the upright 1080x1920, as YouTube names them.
    static func size(_ w: Int, _ h: Int) -> Int {
        let rows = max(min(w, h), max(w, h) * 9 / 16)
        return [144, 240, 360, 480, 720, 1080, 1440, 2160].min { abs($0 - rows) < abs($1 - rows) }!
    }

    /// The best sound alone.
    var sound: String? { (pictures.max { $0.rate < $1.rate }.flatMap { p in sounds.first { $0.group == p.group } } ?? sounds.last)?.url }
    /// Largest first.
    var heights: [Int] { Set(pictures.map(\.height)).sorted(by: >) }
    /// The size shown for a wish: the wish, or the nearest one below it.
    static func nearest(_ want: Int, _ heights: [Int]) -> Int? { heights.filter { $0 <= want }.max() ?? heights.min() }

    /// The list with one size only, or every size when `height` is nil. Nil when the list can be used as it is.
    func only(_ height: Int?) -> String? {
        if height == nil, !dubbed { return nil }
        var some = pictures
        if let height, let h = Self.nearest(height, heights) { some = [pictures.filter { $0.height == h }.max { $0.rate < $1.rate }!] }
        guard !some.isEmpty else { return nil }
        return (["#EXTM3U", "#EXT-X-INDEPENDENT-SEGMENTS"] + sounds.filter { s in some.contains { $0.group == s.group } }.map(\.line) + some.map(\.lines)).joined(separator: "\n") + "\n"
    }
}
