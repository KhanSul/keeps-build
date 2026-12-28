import SwiftUI
import AVFoundation

/// Things to play with, reached from Profile.
struct ToysView: View {
    @Environment(\.dismiss) private var dismiss
    enum Toy: String, CaseIterable, Identifiable {
        case water = "Water out", remix = "Remix", mash = "Mash two songs", pad = "Finger pad"
        var id: String { rawValue }
        var words: String {
            switch self {
            case .water: "Gets water out of the speaker"
            case .remix: "Slowed, sped up, 8D, underwater"
            case .mash: "Two songs at once"
            case .pad: "Slide a finger, hear a tune"
            }
        }
        var art: Art {
            switch self {
            case .water: Art(seed: 11, mood: "calm", shape: .silk, colors: ["#2FA4F7", "#BFE9F2", "#0F4C95"], dark: 0.1, glow: 0.6, flow: 0.7, icon: "drop")
            case .remix: Art(seed: 23, mood: "dream", shape: .aurora, colors: ["#A66BFF", "#F2A7C3", "#3D2AC9"], dark: 0.15, glow: 0.7, flow: 0.8, icon: "headphones")
            case .mash: Art(seed: 5, mood: "energy", shape: .petals, colors: ["#FF5A3C", "#FFC24D", "#D61C68"], dark: 0.1, glow: 0.8, flow: 0.7, icon: "layers")
            case .pad: Art(seed: 31, mood: "calm", shape: .bokeh, colors: ["#1FB98A", "#D8F78A", "#0B6E6E"], dark: 0.1, glow: 0.7, flow: 0.6, icon: "star")
            }
        }
    }

    var body: some View {
        NavigationStack {
            ScrollView(showsIndicators: false) {
                LazyVGrid(columns: [GridItem(.flexible(), spacing: 16), GridItem(.flexible())], spacing: 22) {
                    ForEach(Toy.allCases) { t in
                        NavigationLink(value: t.rawValue) {
                            VStack(alignment: .leading, spacing: 2) {
                                ArtCover(art: t.art, radius: 20)
                                Text(t.rawValue).font(.keeps(17, .bold)).padding(.top, 8)
                                Text(t.words).font(.keeps(14)).foregroundStyle(Color.soft).multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
                            }.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading).contentShape(Rectangle())
                        }.buttonStyle(.plain).accessibilityElement(children: .combine)
                    }
                }.padding(20)
            }
            .foregroundStyle(Color.ink).background { Ground() }
            .navigationTitle("Sound toys").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() }.font(.keeps(17, .medium)) } }
            .navigationDestination(for: String.self) { name in
                Group {
                    switch Toy(rawValue: name) ?? .water {
                    case .water: WaterToy()
                    case .remix: RemixToy()
                    case .mash: MashToy()
                    case .pad: PadToy()
                    }
                }
                .font(.keeps(16)).foregroundStyle(Color.ink).frame(maxWidth: .infinity, maxHeight: .infinity).background { Ground() }
                .navigationTitle(name).navigationBarTitleDisplayMode(.inline)
                .onDisappear { Toys.shared.quiet() }
            }
        }
    }
}

private struct WaterToy: View {
    private let toys = Toys.shared
    @Environment(\.accessibilityReduceMotion) private var still
    @State private var volume = AVAudioSession.sharedInstance().outputVolume
    @State private var done = false
    var body: some View {
        VStack(spacing: 0) {
            Spacer()
            ZStack {
                if toys.left != nil, !still {
                    TimelineView(.animation) { t in
                        let now = t.date.timeIntervalSinceReferenceDate
                        ZStack { ForEach(0..<3, id: \.self) { i in
                            let p = (now / 1.6 + Double(i) / 3).truncatingRemainder(dividingBy: 1)
                            Circle().stroke(Color(red: 0.18, green: 0.6, blue: 0.95).opacity(1 - p), lineWidth: 3).frame(width: 170 + 150 * p, height: 170 + 150 * p)
                        } }.frame(width: 320, height: 320)
                    }
                }
                ArtCover(art: ToysView.Toy.water.art, radius: 85, side: 170).frame(width: 170)
                if let n = toys.left { Text("\(n)").font(.keeps(44, .bold)).foregroundStyle(.white).offset(y: 58).shadow(radius: 6).accessibilityLabel("\(n) seconds left") }
            }.frame(height: 330)
            Text(toys.problem ?? (toys.left != nil ? "Hold the iPhone with the speaker facing down." : done ? "Done. If music still sounds dull, run it again." : "A deep hum shakes the water out. It lasts \(Water.seconds) seconds and is loud."))
                .multilineTextAlignment(.center).font(.keeps(18)).padding(.horizontal, 34)
            if volume < 0.9 { Text("Your volume is at \(Int(volume * 100))%. Turn it all the way up.").font(.keeps(16, .medium)).multilineTextAlignment(.center).padding(.top, 12).padding(.horizontal, 34) }
            Spacer()
            Button(toys.left == nil ? "Start" : "Stop") { done = false; toys.left == nil ? toys.water() : toys.quiet() }.buttonStyle(Pill(strong: true)).padding(.bottom, 30)
        }
        .onChange(of: toys.left) { old, new in if old == 0 || old == 1, new == nil { done = true } }
        .task { while !Task.isCancelled { volume = AVAudioSession.sharedInstance().outputVolume; try? await Task.sleep(for: .milliseconds(500)) } }
    }
}

/// The songs that are on the phone, to put on a deck.
private struct SongPick: View {
    @Environment(Library.self) private var library
    @Environment(\.dismiss) private var dismiss
    let deck: Int
    @State private var find = ""
    var body: some View {
        let songs = library.newest.filter { library.isHere($0.id) && (find.isEmpty || ($0.title + " " + $0.artist).localizedStandardContains(find)) }
        VStack(spacing: 0) {
            SearchField(prompt: "Search your songs", text: $find).padding(.vertical, 12)
            ScrollView(showsIndicators: false) {
                if songs.isEmpty { Text("Only songs saved on this iPhone can be used here.").foregroundStyle(Color.soft).padding(20) }
                LazyVStack(spacing: 0) {
                    ForEach(songs) { t in
                        Button { Toys.shared.choose(t, deck); dismiss() } label: {
                            HStack(spacing: 13) {
                                Cover(id: t.id).frame(width: 48, height: 48)
                                VStack(alignment: .leading, spacing: 3) { Text(t.title).font(.keeps(16, .medium)); Text(t.artist).font(.keeps(14)).foregroundStyle(Color.soft) }.lineLimit(1)
                                Spacer(minLength: 0)
                            }.padding(.horizontal, 20).padding(.vertical, 5).contentShape(Rectangle())
                        }.buttonStyle(.plain)
                    }
                }
            }.scrollDismissesKeyboard(.immediately)
        }.font(.keeps(16)).foregroundStyle(Color.ink).presentationBackground { Ground() }.presentationDetents([.medium, .large])
    }
}

/// A song on a deck, and a way to change it.
private struct DeckRow: View {
    let deck: Int
    @State private var picking = false
    var body: some View {
        let t = Toys.shared.decks[deck].track
        Button { picking = true } label: {
            HStack(spacing: 14) {
                Cover(id: t?.id, radius: 10).frame(width: 64, height: 64)
                VStack(alignment: .leading, spacing: 3) { Text(t?.title ?? "Choose a song").font(.keeps(18, .bold)); Text(t?.artist ?? "From your library").font(.keeps(14)).foregroundStyle(Color.soft) }.lineLimit(1)
                Spacer(minLength: 0)
                Glyph("down", 12).foregroundStyle(Color.soft)
            }.padding(12).background(Color.raised, in: RoundedRectangle(cornerRadius: 18, style: .continuous)).contentShape(Rectangle())
        }.buttonStyle(.plain).accessibilityIdentifier("deck \(deck)").sheet(isPresented: $picking) { SongPick(deck: deck) }
    }
}

private struct SpeedSlider: View {
    @Bindable var deck: Deck
    var body: some View {
        HStack(spacing: 12) {
            Text("Speed").font(.keeps(15, .medium)); Slider(value: $deck.speed, in: 0.6...1.5).accessibilityLabel("Speed")
            Button("\(Int((deck.speed * 100).rounded()))%") { deck.speed = 1 }.font(.keeps(15)).frame(width: 52, height: 44).accessibilityHint("Back to normal")
        }
    }
}

private struct PlayStop: View {
    let both: Bool
    private let toys = Toys.shared
    var body: some View {
        Button(toys.spinning ? "Stop" : "Play") { toys.spinning ? toys.quiet() : toys.spin(both: both) }
            .buttonStyle(Pill(strong: true)).disabled(toys.decks.prefix(both ? 2 : 1).contains { $0.track == nil }).accessibilityIdentifier("toy play").padding(.bottom, 30)
    }
}

private struct RemixToy: View {
    @Environment(Library.self) private var library
    private let toys = Toys.shared
    @State private var on = "Normal"
    private static let looks: [(name: String, speed: Double, room: Double, under: Bool, circle: Bool)] = [
        ("Normal", 1, 0, false, false), ("Slowed", 0.84, 38, false, false), ("Sped up", 1.22, 0, false, false), ("8D", 1, 22, false, true), ("Underwater", 0.95, 18, true, false), ("Cave", 1, 72, false, false)]
    var body: some View {
        VStack(spacing: 20) {
            DeckRow(deck: 0)
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 3), spacing: 8) {
                ForEach(Self.looks, id: \.name) { l in
                    Button { wear(l.name) } label: { Text(l.name).frame(maxWidth: .infinity) }.buttonStyle(Pill(strong: on == l.name)).accessibilityAddTraits(on == l.name ? .isSelected : [])
                }
            }
            SpeedSlider(deck: toys.decks[0])
            if on == "8D" { Text("The song circles around your head. Best with headphones.").foregroundStyle(Color.soft).multilineTextAlignment(.center) }
            if let p = toys.problem { Text(p).foregroundStyle(Color.soft) }
            Spacer()
            PlayStop(both: false)
        }.padding(.horizontal, 20).padding(.top, 16)
        .onAppear {
            wear("Normal")
            // What was playing, or the newest song here.
            let t = Player.shared.current.flatMap { library.isHere($0) ? library.track($0) : nil } ?? library.newest.first { library.isHere($0.id) }
            if let t, toys.decks[0].track == nil { toys.choose(t, 0) }
        }
    }
    private func wear(_ name: String) {
        guard let l = Self.looks.first(where: { $0.name == name }) else { return }
        on = name; let d = toys.decks[0]
        d.speed = l.speed; d.room = l.room; d.under = l.under; toys.circling = l.circle
    }
}

private struct MashToy: View {
    @Bindable private var toys = Toys.shared
    var body: some View {
        VStack(spacing: 12) {
            ForEach(0..<2, id: \.self) { i in
                DeckRow(deck: i)
                HStack(spacing: 6) {
                    Button { toys.decks[i].skip(-5, toys.spinning) } label: { Text("\u{2212}5 s").frame(width: 48, height: 44) }.accessibilityLabel("Back 5 seconds")
                    Button { toys.decks[i].skip(5, toys.spinning) } label: { Text("+5 s").frame(width: 48, height: 44) }.accessibilityLabel("Ahead 5 seconds")
                    SpeedSlider(deck: toys.decks[i])
                }.font(.keeps(15, .medium)).padding(.bottom, 8)
            }
            VStack(spacing: 2) {
                Slider(value: $toys.mix, in: 0...1).accessibilityLabel("Mix")
                HStack { Text("First song"); Spacer(); Text("Second song") }.font(.keeps(14)).foregroundStyle(Color.soft)
            }.padding(.top, 8)
            if let p = toys.problem { Text(p).foregroundStyle(Color.soft) }
            Spacer()
            PlayStop(both: true)
        }.padding(.horizontal, 20).padding(.top, 16)
        .onAppear { for d in toys.decks { d.speed = 1; d.room = 0; d.under = false }; toys.circling = false }
    }
}

private struct PadToy: View {
    @State private var finger: CGPoint?
    var body: some View {
        VStack(spacing: 14) {
            GeometryReader { g in
                ZStack {
                    ArtCover(art: ToysView.Toy.pad.art.bare, radius: 0, side: 400).frame(width: max(g.size.width, g.size.height), height: max(g.size.width, g.size.height)).frame(width: g.size.width, height: g.size.height)
                    HStack(spacing: 0) { ForEach(0..<Pad.notes, id: \.self) { i in Rectangle().fill(.white.opacity(finger.map { Int($0.x / g.size.width * CGFloat(Pad.notes)) == i } == true ? 0.35 : i % 2 == 0 ? 0.06 : 0)) } }
                    if let f = finger { Circle().fill(.white.opacity(0.85)).frame(width: 64, height: 64).position(f).shadow(radius: 12) }
                }
                .clipShape(RoundedRectangle(cornerRadius: 28, style: .continuous)).contentShape(Rectangle())
                .gesture(DragGesture(minimumDistance: 0).onChanged { v in finger = v.location; Toys.shared.touch(v.location.x / g.size.width, v.location.y / g.size.height) }.onEnded { _ in finger = nil; Toys.shared.lift() })
                .accessibilityElement().accessibilityLabel("Finger pad").accessibilityAddTraits(.allowsDirectInteraction)
            }
            Text("Left is low, right is high. Higher up is louder.").foregroundStyle(Color.soft)
        }.padding(20)
    }
}

private extension Art { var bare: Art { var a = self; a.icon = nil; return a } }
