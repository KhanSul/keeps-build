import AppIntents

/// What the buttons outside the app do: Action button, Control Center, Siri, Shortcuts and widgets.
/// iOS may have launched Keeps in the background just for this.
@MainActor
enum Remote {
    /// Thrown, so that Siri and Shortcuts show the sentence in a dialog.
    struct NoFavorites: Error, CustomLocalizedStringResourceConvertible {
        var localizedStringResource: LocalizedStringResource { "You have no Favorites yet. Tap the heart on a song first." }
    }

    static func favorites(shuffle: Bool) async throws {
        let ids = Library.shared.songs(Library.shared.saved.likes).map(\.id)
        guard !ids.isEmpty else { throw NoFavorites() }
        Player.shared.play(ids, shuffle: shuffle)
        await settle()
    }

    static func toggle() async throws {
        let p = Player.shared
        if p.current == nil { try await favorites(shuffle: false); return }
        if p.playing || p.loading { p.pause(); done(); return }
        p.play()
        await settle()
    }

    static func next() async throws {
        if Player.shared.current == nil { try await favorites(shuffle: false); return }
        Player.shared.next()
        await settle()
    }

    /// The player loads on its own time. Returning before there is sound would let iOS suspend Keeps again,
    /// so this waits for it, but not past what iOS allows an intent.
    private static func settle() async {
        for i in 0..<250 {
            try? await Task.sleep(for: .milliseconds(100))
            // A video takes a moment to open without counting as loading, hence the two seconds.
            if !Player.shared.loading, Player.shared.playing || i >= 20 { break }
        }
        done()
    }

    /// iOS redraws the widget as soon as the intent returns, so this cannot wait.
    private static func done() {
        Shown.write()
        Library.shared.saveNow()
    }
}
