import SwiftUI
import AVKit

struct PlayerView: View {
    @Environment(Library.self) private var library
    @Environment(Player.self) private var player
    @Binding var open: Bool
    @State private var pull: CGFloat = 0
    @State private var scrub: Double?
    @State private var top = true

    var body: some View {
        let t = player.current.flatMap { library.track($0) }
        ScrollView(showsIndicators: false) {
            VStack(spacing: 0) {
                VStack(spacing: 0) {
                    HStack {
                        Button { open = false } label: { Icon(name: "down") }.accessibilityLabel("Close player")
                        Spacer()
                        if let id = t?.id { Button { Videos.shared.open = id } label: { Icon(name: "tv") }.accessibilityLabel("Video") }
                        AirPlay().frame(width: 44, height: 44).overlay { Glyph("airplay", 20).allowsHitTesting(false) }
                    }.padding(.horizontal, 10)
                    Cover(id: t?.id, radius: 18).padding(.horizontal, 28).padding(.top, 6)
                }
                HStack(alignment: .top) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(t?.title ?? "Nothing playing").font(.keeps(26, .bold)).lineLimit(2)
                        Text(t?.artist ?? "").font(.keeps(17)).foregroundStyle(Color.soft).lineLimit(1)
                    }
                    Spacer()
                    if let id = t?.id { HeartButton(song: id, size: 26).frame(width: 56, height: 56) }
                }.padding(.leading, 28).padding(.trailing, 16).padding(.top, 24)
                VStack(spacing: 2) {
                    Slider(value: Binding(get: { scrub ?? player.time }, set: { scrub = $0 }), in: 0...max(1, player.duration)) { editing in
                        if !editing, let s = scrub { player.seek(s); scrub = nil }
                    }.tint(Color.ink).accessibilityLabel("Position").accessibilityValue((scrub ?? player.time).clock)
                    HStack { Text((scrub ?? player.time).clock); Spacer(); Text("-" + max(0, player.duration - (scrub ?? player.time)).clock) }
                        .font(.keeps(13)).foregroundStyle(Color.soft)
                }.padding(.horizontal, 28).padding(.top, 14)
                HStack {
                    Button { player.toggleShuffle() } label: { Icon(name: "shuffle") }.foregroundStyle(player.shuffled ? Color.ink : Color.soft)
                        .accessibilityLabel("Shuffle").accessibilityValue(player.shuffled ? "On" : "Off")
                    Spacer()
                    Button { player.previous() } label: { Icon(name: "previous", size: 25, fill: true) }.accessibilityLabel("Previous")
                    Spacer()
                    Button { player.toggle() } label: {
                        Group { if player.loading { ProgressView().tint(Color.ground) } else { Glyph(player.playing ? "pause" : "play", 29, fill: true) } }
                            .foregroundStyle(Color.ground).frame(width: 74, height: 74).background(Color.ink, in: Circle())
                    }.accessibilityLabel(player.playing ? "Pause" : "Play")
                    Spacer()
                    Button { player.next() } label: { Icon(name: "next", size: 25, fill: true) }.accessibilityLabel("Next")
                    Spacer()
                    Button { player.repeating = Player.Repeat(rawValue: (player.repeating.rawValue + 1) % 3)! } label: { Icon(name: player.repeating == .one ? "loop-one" : "loop") }
                        .foregroundStyle(player.repeating == .off ? Color.soft : Color.ink)
                        .accessibilityLabel("Repeat").accessibilityValue(["Off", "All", "One song"][player.repeating.rawValue])
                }.padding(.horizontal, 20).padding(.top, 10)
                LazyVStack(spacing: 0) {
                    let (next, again) = player.coming
                    if !next.isEmpty { Heading("Up next"); queue(next) }
                    if !again.isEmpty { Heading(next.isEmpty ? "Up next, from the start" : "From the start"); queue(again) }
                    if next.isEmpty, again.isEmpty {
                        let rest = library.newest.filter { $0.id != t?.id }
                        if !rest.isEmpty {
                            Heading("More from your library")
                            ForEach(rest) { s in SongRow(track: s, swipes: false) { player.play(library.around(s.id, library.newest), from: s.id) } }
                        }
                    }
                }.padding(.bottom, 24)
            }
        }
        .foregroundStyle(Color.ink).background { Backdrop() }
        .overlay(alignment: .top) { Color.clear.frame(height: 0).background(alignment: .bottom) { Backdrop(top: true).opacity(0.94) } }
        .onScrollGeometryChange(for: Bool.self) { $0.contentOffset.y + $0.contentInsets.top < 60 } action: { _, now in top = now }
        .offset(y: pull)
        .gesture(PullDown(on: top, moved: { pull = $0 }, ended: { if $0 > 110 { open = false } else { withAnimation(.snappy) { pull = 0 } } }))
        .accessibilityIdentifier("player")
    }

    private func queue(_ places: Range<Int>) -> some View {
        ForEach(places, id: \.self) { i in
            if player.queue.indices.contains(i), let s = library.track(player.queue[i]) { SongRow(track: s, swipes: false) { player.jump(to: i) } }
        }
    }
}

/// The system's own output picker, with the drawing replaced by ours.
struct AirPlay: UIViewRepresentable {
    func makeUIView(context: Context) -> AVRoutePickerView {
        let v = AVRoutePickerView(); v.tintColor = .clear; v.activeTintColor = .clear; return v
    }
    func updateUIView(_ v: AVRoutePickerView, context: Context) {}
}
