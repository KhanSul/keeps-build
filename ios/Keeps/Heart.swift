import SwiftUI
import UIKit
import Observation

/// The playlist pop-up that opens while the heart is held.
/// One finger does everything: hold, slide onto a playlist, let go.
@MainActor @Observable
final class Picker {
    static let shared = Picker()
    static let row: CGFloat = 54, head: CGFloat = 42, width: CGFloat = 262
    /// Stands for the "New playlist" row, which never scrolls away.
    static let new = -1

    private(set) var song: String?
    private(set) var frame = CGRect.zero
    private(set) var hover: Int?
    private(set) var dragging = false
    var offset: CGFloat = 0
    var naming = false
    private(set) var namingSong: String?

    @ObservationIgnored private var start = CGPoint.zero
    @ObservationIgnored private var finger = CGPoint.zero
    @ObservationIgnored private var scroller: Task<Void, Never>?
    @ObservationIgnored private var atEdge: Date?
    @ObservationIgnored private let click = UISelectionFeedbackGenerator()

    #if DEBUG
    /// Read by the simulator test script when the gesture misbehaves.
    static func trace(_ s: String) {
        let u = Files.base.appending(path: "gesture.log")
        try? (((try? String(contentsOf: u, encoding: .utf8)) ?? "") + s + "\n").write(to: u, atomically: true, encoding: .utf8)
    }
    #endif

    private var count: Int { Library.shared.playlists.count }
    /// Half a row shows at the end, so a longer list looks scrollable.
    var listHeight: CGFloat { min(CGFloat(count), 5.5) * Self.row }
    var maxOffset: CGFloat { max(0, CGFloat(count) * Self.row - listHeight) }

    func open(_ song: String, at p: CGPoint, in area: CGSize, dragging: Bool) {
        let h = Self.head + listHeight + Self.row
        // The list opens to the left of the thumb, above it when there is room, so the hand does not cover it.
        let x = max(12, min(p.x + 16 - Self.width, area.width - Self.width - 12))
        let above = p.y - 34 - h > 50
        let y = above ? p.y - 34 - h : max(50, min(p.y + 34, area.height - h - 34))
        frame = CGRect(x: x, y: y, width: Self.width, height: h)
        self.song = song; self.dragging = dragging; start = p; finger = p; offset = 0; hover = nil; atEdge = nil
        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
        click.prepare()
        guard dragging else { return }
        scroller?.cancel()
        scroller = Task { [weak self] in
            while !Task.isCancelled { try? await Task.sleep(for: .milliseconds(16)); self?.edgeScroll() }
        }
    }

    /// From a menu: the list opens in the middle of the screen, for ordinary taps.
    func openInMiddle(_ song: String) {
        let s = (UIApplication.shared.connectedScenes.first as? UIWindowScene)?.screen.bounds.size ?? CGSize(width: 390, height: 844)
        // Wait for the menu to close first.
        Task { try? await Task.sleep(for: .milliseconds(350)); open(song, at: CGPoint(x: s.width / 2 + Self.width / 2 - 16, y: s.height * 0.72), in: s, dragging: false) }
    }

    func move(_ p: CGPoint) { finger = p; setHover(rowAt(p)) }

    func release(_ p: CGPoint) {
        scroller?.cancel(); dragging = false
        if let r = rowAt(p) { choose(r); return }
        hover = nil
        // Let go without sliding anywhere: leave the list up for ordinary taps.
        if hypot(p.x - start.x, p.y - start.y) < 16 || frame.contains(p) { return }
        close()
    }

    func choose(_ r: Int) {
        guard let song else { return }
        if r == Self.new { create(with: song) }
        else if Library.shared.playlists.indices.contains(r) {
            Library.shared.toggle(song, in: Library.shared.playlists[r].id)
            UINotificationFeedbackGenerator().notificationOccurred(.success)
        }
        close()
    }

    /// Opens the page for a new playlist, with this song in it if there is one.
    func create(with song: String?) { namingSong = song; naming = true }

    func close() { scroller?.cancel(); song = nil; hover = nil; dragging = false }

    private func rowAt(_ p: CGPoint) -> Int? {
        guard frame.insetBy(dx: -14, dy: 0).contains(p) else { return nil }
        let y = p.y - frame.minY - Self.head
        if y < 0 { return nil }
        if y >= listHeight { return Self.new }
        let i = Int((y + offset) / Self.row)
        return i < count ? i : nil
    }

    private func setHover(_ r: Int?) {
        guard r != hover else { return }
        hover = r
        if r != nil { click.selectionChanged() }
    }

    private func edgeScroll() {
        guard dragging, maxOffset > 0, frame.insetBy(dx: -14, dy: 0).contains(finger) else { return }
        let y = finger.y - frame.minY - Self.head, edge: CGFloat = 34
        guard y >= 0, y < listHeight, y < edge || y > listHeight - edge else { atEdge = nil; return }
        // Only a finger that rests at the edge scrolls. One passing through must not move the rows it is aiming for.
        let since = atEdge ?? Date(); atEdge = since
        guard Date().timeIntervalSince(since) > 0.3 else { return }
        offset = y < edge ? max(0, offset - 4) : min(maxOffset, offset + 4)
        setHover(rowAt(finger))
    }
}

/// Tap: favorite. Hold: open the playlists and keep following the finger.
/// UIKit recognizers are used because they never fight with scrolling lists.
struct HeartButton: UIViewRepresentable {
    @Environment(Library.self) private var library
    let song: String
    var size: CGFloat = 19

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIView(context: Context) -> UIButton {
        let b = UIButton(type: .custom)
        b.addTarget(context.coordinator, action: #selector(Coordinator.tap), for: .touchUpInside)
        let hold = UILongPressGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.hold(_:)))
        hold.minimumPressDuration = 0.28
        b.addGestureRecognizer(hold)
        b.isAccessibilityElement = true
        return b
    }

    func updateUIView(_ b: UIButton, context: Context) {
        let on = library.isLiked(song)
        context.coordinator.song = song
        if context.coordinator.drawn != on {   // lists update often, and drawing is slow
            context.coordinator.drawn = on
            let side = CGSize(width: size, height: size)
            let icon = UIGraphicsImageRenderer(size: side).image { _ in UIImage(named: on ? "i.heart.fill" : "i.heart")?.draw(in: CGRect(origin: .zero, size: side)) }
            b.setImage(icon.withRenderingMode(.alwaysTemplate), for: .normal)
        }
        b.tintColor = on ? UIColor(Color.heart) : UIColor(Color.soft)
        b.accessibilityIdentifier = "heart"
        b.accessibilityLabel = "Favorite"
        b.accessibilityValue = on ? "On" : "Off"
        b.accessibilityHint = "Touch and hold to choose a playlist"
        let co = context.coordinator
        b.accessibilityCustomActions = [UIAccessibilityCustomAction(name: "Add to playlist") { [weak b] _ in
            if let b { co.openForTaps(b) }
            return true
        }]
    }

    @MainActor final class Coordinator: NSObject {
        var song = ""
        var drawn: Bool?
        @objc func tap() { UIImpactFeedbackGenerator(style: .light).impactOccurred(); Library.shared.toggleLike(song) }
        @objc func hold(_ g: UILongPressGestureRecognizer) {
            let p = g.location(in: nil)
            #if DEBUG
            Picker.trace("state \(g.state.rawValue) at \(Int(p.x)),\(Int(p.y)) box \(Picker.shared.frame) hover \(String(describing: Picker.shared.hover)) offset \(Int(Picker.shared.offset))")
            #endif
            switch g.state {
            case .began: Picker.shared.open(song, at: p, in: g.view?.window?.bounds.size ?? .zero, dragging: true)
            case .changed: Picker.shared.move(p)
            case .ended: Picker.shared.release(p)
            case .cancelled, .failed: Picker.shared.close()
            default: break
            }
        }
        func openForTaps(_ v: UIView) {
            guard let w = v.window else { return }
            Picker.shared.open(song, at: v.convert(CGPoint(x: v.bounds.midX, y: v.bounds.midY), to: nil), in: w.bounds.size, dragging: false)
        }
    }
}

struct PickerOverlay: View {
    @Environment(Library.self) private var library
    @Environment(Picker.self) private var picker
    @Environment(\.accessibilityReduceMotion) private var still
    @State private var from: CGFloat?

    var body: some View {
        ZStack(alignment: .topLeading) {
            if let song = picker.song {
                Color.black.opacity(0.4).ignoresSafeArea().onTapGesture { picker.close() }
                    .accessibilityLabel("Close").accessibilityAddTraits(.isButton)
                box(song).frame(width: picker.frame.width, height: picker.frame.height)
                    .offset(x: picker.frame.minX, y: picker.frame.minY)
                    .transition(still ? .opacity : .scale(scale: 0.86, anchor: .trailing).combined(with: .opacity))
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .ignoresSafeArea()
        .animation(.snappy(duration: 0.18), value: picker.song)
    }

    private func box(_ song: String) -> some View {
        VStack(spacing: 0) {
            Text("Add to playlist").font(.keeps(14, .medium)).foregroundStyle(Color.soft)
                .frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 16).frame(height: Picker.head)
            VStack(spacing: 0) {
                ForEach(Array(library.playlists.enumerated()), id: \.element.id) { i, p in
                    row(i, p.name, on: p.songs.contains(song)) { ArtCover(art: p.art, radius: 6, side: 36) }
                }
            }
            .offset(y: -picker.offset)
            .frame(height: picker.listHeight, alignment: .top).clipped()
            .contentShape(Rectangle())
            .simultaneousGesture(DragGesture(minimumDistance: 8).onChanged { v in
                let f = from ?? picker.offset; from = f
                picker.offset = min(max(0, f - v.translation.height), picker.maxOffset)
            }.onEnded { _ in from = nil })
            row(Picker.new, "New playlist", on: false) { Glyph("add", 17).frame(width: 36, height: 36) }
                .overlay(alignment: .top) { Color.line.frame(height: 1) }
        }
        .foregroundStyle(Color.ink)
        .background(Color.popup)
        .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
        .overlay { RoundedRectangle(cornerRadius: 20, style: .continuous).stroke(Color.line) }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("picker")
    }

    private func row(_ i: Int, _ name: String, on: Bool, @ViewBuilder icon: () -> some View) -> some View {
        let hot = picker.hover == i
        return Button { picker.choose(i) } label: {
            HStack(spacing: 12) {
                icon().frame(width: 36, height: 36)
                Text(name).font(.keeps(17, .medium)).lineLimit(1)
                Spacer(minLength: 0)
                if on { Glyph("tick", 16).accessibilityElement().accessibilityLabel("Already in it") }
            }
            .scaleEffect(hot && !still ? 1.05 : 1, anchor: .leading)
            .padding(.horizontal, 14).frame(height: Picker.row)
            .foregroundStyle(hot ? Color.ground : Color.ink).background(hot ? Color.ink : Color.clear)
            .contentShape(Rectangle())
        }.buttonStyle(.plain)
    }
}
