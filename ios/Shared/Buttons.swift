import AppIntents

// The widget extension needs these types to draw its buttons. Because they are AudioPlaybackIntent,
// iOS performs them in the app's process, so only the app's copy does anything.

struct PlayFavorites: AudioPlaybackIntent {
    static let title: LocalizedStringResource = "Play Favorites"
    static let description = IntentDescription("Plays your Favorites from the newest.")
    static let openAppWhenRun = false

    @MainActor func perform() async throws -> some IntentResult {
        #if !WIDGETS
        try await Remote.favorites(shuffle: false)
        #endif
        return .result()
    }
}

struct ShuffleFavorites: AudioPlaybackIntent {
    static let title: LocalizedStringResource = "Shuffle Favorites"
    static let description = IntentDescription("Plays your Favorites in a random order.")
    static let openAppWhenRun = false

    @MainActor func perform() async throws -> some IntentResult {
        #if !WIDGETS
        try await Remote.favorites(shuffle: true)
        #endif
        return .result()
    }
}

struct PlayOrPause: AudioPlaybackIntent {
    static let title: LocalizedStringResource = "Play or pause"
    static let description = IntentDescription("Pauses Keeps, or goes on where it stopped.")
    static let openAppWhenRun = false

    @MainActor func perform() async throws -> some IntentResult {
        #if !WIDGETS
        try await Remote.toggle()
        #endif
        return .result()
    }
}

struct NextSong: AudioPlaybackIntent {
    static let title: LocalizedStringResource = "Next song"
    static let description = IntentDescription("Skips to the next song in Keeps.")
    static let openAppWhenRun = false

    @MainActor func perform() async throws -> some IntentResult {
        #if !WIDGETS
        try await Remote.next()
        #endif
        return .result()
    }
}
