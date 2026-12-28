import SwiftUI

/// The equalizer: a choice of sounds, ten sliders and the headphones.
struct SoundView: View {
    @Environment(\.dismiss) private var dismiss
    private let sound = Sound.shared
    private static let choices: [(String, String)] = [("flat", "Flat"), ("auto", "Auto")] + Tones.presets.map { ($0.id, $0.name) } + [("own", "My own")]
    private static let labels = ["32", "64", "125", "250", "500", "1k", "2k", "4k", "8k", "16k"]

    var body: some View {
        @Bindable var sound = sound
        NavigationStack {
            ScrollView(showsIndicators: false) {
                VStack(alignment: .leading, spacing: 0) {
                    LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 3), spacing: 8) {
                        ForEach(Self.choices, id: \.0) { id, name in
                            Button { sound.choice = id } label: { Text(name).frame(maxWidth: .infinity) }
                                .buttonStyle(Pill(strong: sound.choice == id))
                                .accessibilityAddTraits(sound.choice == id ? .isSelected : [])
                        }
                    }.padding(.horizontal, 20).padding(.top, 12)
                    if sound.choice == "auto" { note(picked) }
                    HStack(spacing: 0) {
                        ForEach(0..<10, id: \.self) { i in
                            Fader(gain: sound.taste[i], label: Self.labels[i]) { sound.move(i, to: $0) }
                        }
                    }.padding(.horizontal, 12).padding(.top, 24)
                    Heading("Headphones")
                    SwiftUI.Picker("Headphones", selection: $sound.headphones) {
                        Text("None").tag("none")
                        ForEach(Tones.models, id: \.id) { Text($0.name).tag($0.id) }
                    }.pickerStyle(.menu).labelsHidden().tint(Color.accent).frame(minHeight: 44).padding(.horizontal, 8)
                    note("These curves even out the average measured sound of one model toward a neutral target. Each suits only that model, so choose None for other headphones or the speaker. AirPods already tune themselves, so this is optional.")
                    note("Curves from AutoEq by Jaakko Pasanen (MIT), with measurements by crinacle, Rtings and oratory1990.")
                    note("Works for songs saved on this iPhone. Videos, and songs played without saving them, sound as they are.")
                }.padding(.bottom, 30)
            }
            .foregroundStyle(Color.ink).background { Ground() }
            .navigationTitle("Sound").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() }.font(.keeps(17, .medium)) } }
        }.presentationBackground(Color.ground)
    }

    private var picked: String {
        let asks = " It may ask Apple's song search, sending the title and artist."
        guard let id = Player.shared.current, let p = sound.genres[id] else { return "Auto picks a sound once it knows a song's genre." + asks }
        guard let name = Tones.presets.first(where: { $0.id == p })?.name else { return "Auto keeps this song flat." + asks }
        return "Auto picked \(name) for this song." + asks
    }

    private func note(_ words: String) -> some View {
        Text(words).font(.keeps(13)).foregroundStyle(Color.soft).padding(.horizontal, 20).padding(.top, 10)
    }
}

/// An upright slider from -12 to 12 dB. A tap does nothing, so the curve is not changed by accident.
private struct Fader: View {
    let gain: Double
    let label: String
    let set: (Double) -> Void

    var body: some View {
        VStack(spacing: 8) {
            GeometryReader { g in
                let room = g.size.height - 18
                ZStack(alignment: .top) {
                    Capsule().fill(Color.line).frame(width: 3)
                    Circle().fill(Color.ink).frame(width: 18, height: 18).offset(y: room * (12 - gain) / 24)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                .contentShape(Rectangle())
                .gesture(DragGesture(minimumDistance: 4).onChanged { v in
                    set(min(12, max(-12, (12 - 24 * Double((v.location.y - 9) / room)).rounded())))
                })
            }.frame(height: 170)
            Text(label).font(.keeps(11)).foregroundStyle(Color.soft).lineLimit(1)
        }
        .accessibilityElement()
        .accessibilityLabel(label)
        .accessibilityValue("\(Int(gain)) decibels")
        .accessibilityAdjustableAction { way in
            switch way {
            case .increment: set(min(12, gain + 1))
            case .decrement: set(max(-12, gain - 1))
            @unknown default: break
            }
        }
    }
}
