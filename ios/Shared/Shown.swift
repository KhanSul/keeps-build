import Foundation
#if !WIDGETS
import UIKit
import WidgetKit
#endif

/// What the widgets show of the app, left as two small files in the shared group folder.
/// Without an App Group, as in the build with no widgets, nothing is written or read.
struct Shown: Codable, Equatable {
    var id: String, title: String, artist: String
    var playing: Bool, cover: Bool

    /// Signing tools may rename the group, so its name is read from what they signed with.
    static let folder: URL? = {
        var names = Bundle.main.object(forInfoDictionaryKey: "ALTAppGroups") as? [String] ?? []
        if let u = Bundle.main.url(forResource: "embedded", withExtension: "mobileprovision"), let d = try? Data(contentsOf: u),
           let from = d.range(of: Data("<?xml".utf8)), let to = d.range(of: Data("</plist>".utf8), in: from.upperBound..<d.endIndex),
           let plist = try? PropertyListSerialization.propertyList(from: d.subdata(in: from.lowerBound..<to.upperBound), options: [], format: nil) as? [String: Any],
           let rights = plist["Entitlements"] as? [String: Any] {
            names += rights["com.apple.security.application-groups"] as? [String] ?? []
        }
        names.append("group.app.keeps.personal")
        return names.lazy.compactMap { FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: $0) }.first
    }()
    private static var file: URL? { folder?.appending(path: "now.json") }
    static var picture: URL? { folder?.appending(path: "now.jpg") }

    static func read() -> Shown? { file.flatMap { try? Data(contentsOf: $0) }.flatMap { try? JSONDecoder().decode(Shown.self, from: $0) } }

    #if !WIDGETS
    /// For the player. It waits one turn, so a change that is halfway done is not written down.
    @MainActor static func update() {
        guard folder != nil else { return }
        Task { @MainActor in write() }
    }

    @MainActor static func write() {
        guard let file, let picture else { return }
        var now: Shown?, image: UIImage?
        if let id = Player.shared.current, let t = Library.shared.track(id) {
            image = Covers.image(id)
            now = Shown(id: id, title: t.title, artist: t.artist, playing: Player.shared.playing, cover: image != nil)
        }
        let old = read()
        guard now != old else { return }
        // Widgets are drawn with the phone locked too.
        let how: Data.WritingOptions = [.atomic, .completeFileProtectionUntilFirstUserAuthentication]
        if now?.id != old?.id || now?.cover != old?.cover {
            try? FileManager.default.removeItem(at: picture)
            if let image { try? small(image).write(to: picture, options: how) }
        }
        if let now, let d = try? JSONEncoder().encode(now) { try? d.write(to: file, options: how) }
        else { try? FileManager.default.removeItem(at: file) }
        WidgetCenter.shared.reloadAllTimelines()
    }

    /// Widgets get very little memory, so the cover is cut square and made small.
    private static func small(_ i: UIImage) -> Data {
        let side: CGFloat = 320, k = side / max(1, min(i.size.width, i.size.height)), w = i.size.width * k, h = i.size.height * k
        let f = UIGraphicsImageRendererFormat(); f.scale = 1; f.opaque = true
        return UIGraphicsImageRenderer(size: CGSize(width: side, height: side), format: f).jpegData(withCompressionQuality: 0.85) { _ in
            i.draw(in: CGRect(x: (side - w) / 2, y: (side - h) / 2, width: w, height: h))
        }
    }
    #endif
}
