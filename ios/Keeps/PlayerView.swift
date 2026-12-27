import SwiftUI
import AVKit

struct PlayerView: View {
    @Environment(Library.self) private var library
    @Environment(Player.self) private var player
    @Binding var open: Bool
    @State private var pull: CGFloat = 0
    private let videos = Videos.shared
    @State private var top = true
    @State private var artist: String?
    @State private var page: Extra?
    enum Extra: String, Identifiable { case lyrics, sound; var id: String { rawValue } }

    var body: some View {
        let t = player.current.flatMap { library.track($0) }
        ScrollView(showsIndicators: false) {
            VStack(spacing: 0) {
                VStack(spacing: 0) {
                    HStack {
                        Button { open = false } label: { Icon(name: "down") }.accessibilityLabel("Close player")
                        Spacer()
                        if let id = t?.id {
                            let film = player.film != nil || (player.watching && (videos.arriving[id] != nil || videos.problems[id] != nil))
                            SwiftUI.Picker("Song or video", selection: Binding(get: { film }, set: { player.watch($0) })) { Text("Song").tag(false); Text("Video").tag(true) }
                                .pickerStyle(.segmented).labelsHidden().frame(width: 168)
                        }
                        Spacer()
                        AirPlay().frame(width: 44, height: 44).overlay { Glyph("airplay", 20).allowsHitTesting(false) }
                    }.padding(.horizontal, 10)
                    // The video sits where the cover was, so nothing below it moves.
                    Cover(id: t?.id, radius: 18).opacity(player.film == nil ? 1 : 0).overlay { saving(t) }.padding(.horizontal, 28).padding(.top, 6)
                        .overlay { film.padding(.horizontal, 12) }
                }
                HStack(alignment: .top) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(t?.title ?? "Nothing playing").font(.keeps(26, .bold)).lineLimit(2)
                        Text(t?.artist ?? "").font(.keeps(17)).foregroundStyle(Color.soft).lineLimit(1)
                    }
                    Spacer()
                    if let id = t?.id { HeartButton(song: id, size: 26).frame(width: 56, height: 56) }
                    if let t { more(t) }
                }.padding(.leading, 28).padding(.trailing, 12).padding(.top, 24)
                Scrubber(tint: Color.ink).padding(.horizontal, 28).padding(.top, 14)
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
                    Button { player.turnRepeat() } label: { Icon(name: player.repeating == .one ? "loop-one" : "loop") }
                        .foregroundStyle(player.repeating == .off ? Color.soft : Color.ink)
                        .accessibilityLabel("Repeat").accessibilityValue(["Off", "All", "One song"][player.repeating.rawValue])
                }.padding(.horizontal, 20).padding(.top, 10)
                LazyVStack(spacing: 0) {
                    let (next, again) = player.coming
                    let own = next.lowerBound..<max(next.lowerBound, min(next.upperBound, player.grown ?? next.upperBound)), more = own.upperBound..<next.upperBound
                    if !own.isEmpty { Heading("Up next"); queue(own) }
                    if !more.isEmpty { Heading("Similar songs"); queue(more) }
                    if player.repeating == .off {
                        Toggle("Go on with similar songs", isOn: Binding(get: { player.goesOn }, set: { player.goesOn = $0 })).tint(.green).font(.keeps(16)).padding(.horizontal, 20).padding(.top, 18)
                    }
                    if !again.isEmpty { Heading(player.repeating == .off ? "Earlier in this list" : next.isEmpty ? "Up next, from the start" : "From the start"); queue(again) }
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
        .sheet(item: Binding(get: { artist.map(Named.init) }, set: { artist = $0?.name })) { n in NavigationStack { OwnArtistView(name: n.name).spots() } }
        .sheet(item: $page) { p in if p == .sound { SoundView() } else { LyricsView() } }
        // Turning the iPhone sideways opens the video large, and turning it back closes it.
        .onAppear { UIDevice.current.beginGeneratingDeviceOrientationNotifications() }
        .onDisappear { UIDevice.current.endGeneratingDeviceOrientationNotifications() }
        .onReceive(NotificationCenter.default.publisher(for: UIDevice.orientationDidChangeNotification)) { _ in
            let o = UIDevice.current.orientation
            if o.isLandscape, player.film != nil { videos.full = true } else if o == .portrait { videos.full = false }
        }
    }

    private func more(_ t: Track) -> some View {
        Menu {
            if library.isGuest(t.id) { Button("Save to library", image: ImageResource(name: "i.add", bundle: .main)) { library.keep(t.id); library.say("Saved to your library") } }
            Button("Lyrics", image: ImageResource(name: "i.microphone.fill", bundle: .main)) { page = .lyrics }
            Button("Sound", image: ImageResource(name: "i.equalizer", bundle: .main)) { page = .sound }
            Button("Play songs like this", image: ImageResource(name: "i.wand", bundle: .main)) { Task { await player.radio(t) } }
            if !t.artist.isEmpty { Button("Go to artist", image: ImageResource(name: "i.user-circle", bundle: .main)) { artist = Artists.first(t.artist) } }
            Button("Add to playlist", image: ImageResource(name: "i.folder-plus", bundle: .main)) { Picker.shared.openInMiddle(t.id) }
            Menu {
                ForEach([15, 30, 45, 60], id: \.self) { m in Button("\(m) minutes") { player.sleep(minutes: m); library.say("Stops in \(m) minutes") } }
                Button("At the end of this song") { player.sleepAfterThisSong(); library.say("Stops after this song") }
                if player.sleepAt != nil || player.sleepAfterSong { Button("Turn off") { player.sleep(minutes: nil) } }
            } label: { Label(player.sleepAt.map { "Sleep timer, \($0.formatted(date: .omitted, time: .shortened))" } ?? (player.sleepAfterSong ? "Sleep timer, after this song" : "Sleep timer"), image: "i.moon") }
            if let u = URL(string: t.link) { ShareLink(item: u) { Label("Share", image: "i.up") } }
        } label: { Icon(name: "more-horizontal", size: 22).frame(height: 56) }.accessibilityLabel("More for this song")
    }

    @ViewBuilder private var film: some View {
        // Only one place can show a video at a time.
        if let f = player.film, !videos.full {
            FilmView(film: f).aspectRatio(16 / 9, contentMode: .fit).background(.black).clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                .overlay(alignment: .bottomTrailing) {
                    Image(systemName: "arrow.up.left.and.arrow.down.right").font(.system(size: 14, weight: .semibold)).foregroundStyle(.white)
                        .frame(width: 34, height: 34).background(.black.opacity(0.5), in: Circle()).padding(8)
                }
                .contentShape(Rectangle()).onTapGesture { videos.full = true }
                .accessibilityElement().accessibilityLabel("Full screen").accessibilityAddTraits(.isButton)
        }
    }

    /// Over the cover while the video is on its way. The song plays on.
    @ViewBuilder private func saving(_ t: Track?) -> some View {
        if let t, player.watching, player.film == nil, videos.arriving[t.id] != nil || videos.problems[t.id] != nil {
            VStack(spacing: 12) {
                if let p = videos.problems[t.id] {
                    Text(p).multilineTextAlignment(.center)
                    Button("Try again") { player.watch(true) }.font(.keeps(16, .bold)).underline()
                } else {
                    Text("Saving the video, \(Int((videos.arriving[t.id] ?? 0) * 100))%")
                    ProgressView(value: videos.arriving[t.id] ?? 0).tint(.white).frame(width: 180)
                }
            }.font(.keeps(16, .medium)).foregroundStyle(.white).padding(20).frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(.black.opacity(0.6), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        }
    }

    private func queue(_ places: Range<Int>) -> some View {
        ForEach(places, id: \.self) { i in
            if player.queue.indices.contains(i), let s = library.track(player.queue[i]) { SongRow(track: s, remove: { player.skip(i) }, place: "Up next") { player.jump(to: i) } }
        }
    }
}

private struct Named: Identifiable { let name: String; var id: String { name } }

/// Where the song is, and a way to go elsewhere in it.
struct Scrubber: View {
    @Environment(Player.self) private var player
    let tint: Color
    var moved: () -> Void = {}
    @State private var scrub: Double?
    var body: some View {
        let now = scrub ?? player.time
        VStack(spacing: 2) {
            Bar(value: now, end: max(1, player.duration), tint: tint, words: now.clock) { scrub = $0; moved() } done: { if let s = $0 { player.seek(s) }; scrub = nil }
                .frame(height: 31)
            HStack { Text(now.clock); Spacer(); Text("-" + max(0, player.duration - now).clock) }.font(.keeps(13)).foregroundStyle(tint.opacity(0.65))
        }
    }
}

/// UIKit's slider, because SwiftUI's does not tell when a touch was taken away from it, and the time then stood still.
private struct Bar: UIViewRepresentable {
    let value: Double, end: Double, tint: Color, words: String
    let moving: (Double) -> Void
    let done: (Double?) -> Void

    final class Coordinator: NSObject {
        var of: Bar
        init(_ t: Bar) { of = t }
        /// VoiceOver moves it without a finger.
        @objc func moved(_ s: UISlider) { if s.isTracking { of.moving(Double(s.value)) } else { of.done(Double(s.value)) } }
        @objc func up(_ s: UISlider) { of.done(Double(s.value)) }
        @objc func taken(_ s: UISlider) { of.done(nil) }
    }
    func makeCoordinator() -> Coordinator { Coordinator(self) }
    func makeUIView(context c: Context) -> UISlider {
        let s = UISlider()
        s.addTarget(c.coordinator, action: #selector(Coordinator.moved), for: .valueChanged)
        s.addTarget(c.coordinator, action: #selector(Coordinator.up), for: [.touchUpInside, .touchUpOutside])
        s.addTarget(c.coordinator, action: #selector(Coordinator.taken), for: .touchCancel)
        s.accessibilityLabel = "Position"
        s.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        return s
    }
    func updateUIView(_ s: UISlider, context c: Context) {
        c.coordinator.of = self
        s.minimumTrackTintColor = UIColor(tint); s.maximumValue = Float(end)
        if !s.isTracking { s.value = Float(value) }
        s.accessibilityValue = words
    }
}

/// The system's own output picker, with the drawing replaced by ours.
struct AirPlay: UIViewRepresentable {
    func makeUIView(context: Context) -> AVRoutePickerView {
        let v = AVRoutePickerView(); v.tintColor = .clear; v.activeTintColor = .clear; return v
    }
    func updateUIView(_ v: AVRoutePickerView, context: Context) {}
}
