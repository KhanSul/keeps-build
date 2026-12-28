import Foundation

/// The weekly mix: songs the person has not heard, found the way Spotify's Discover Weekly found them around 2019.
/// A song that keeps turning up next to several songs someone loves, and that they do not know yet, is likely to be loved too.
/// Spotify counted that over its users' playlists. Here each radio on YouTube Music stands in for a pile of playlists.
struct Mix: Codable {
    var week: String
    var items: [Item]
    /// Names of the songs of earlier weeks, newest week first, so none comes back soon.
    var past: [[String]] = []
}

enum Mixer {
    struct Radio { var weight: Double; var items: [Item] }

    /// The Monday the week began on, such as 2026-12-28.
    static func week(_ d: Date, _ zone: TimeZone = .current) -> String {
        var c = Calendar(identifier: .iso8601); c.timeZone = zone
        let p = c.dateComponents([.year, .month, .day], from: c.dateInterval(of: .weekOfYear, for: d)?.start ?? d)
        return String(format: "%04d-%02d-%02d", p.year ?? 0, p.month ?? 0, p.day ?? 0)
    }

    /// One song under any of its uploads: versions in brackets and signs do not count.
    static func name(_ title: String, _ artist: String) -> String {
        title.lowercased().replacingOccurrences(of: #"[\(\[].*|[^\p{L}\p{N}]"#, with: "", options: .regularExpression) + "|" + Artists.key(Artists.first(artist))
    }

    /// `known` and `past` are names as above, `heard` the artists already listened to.
    static func pick(_ radios: [Radio], known: Set<String>, past: Set<String>, heard: Set<String>, most: Int = 30) -> [Item] {
        var score: [String: Double] = [:], first: [String: Item] = [:], from: [String: Int] = [:]
        for (n, r) in radios.enumerated() {
            var here = Set<String>()
            for (place, i) in r.items.enumerated() {
                let k = name(i.title, i.artist)
                guard i.videoId != nil, !known.contains(k), !past.contains(k), here.insert(k).inserted else { continue }
                // Long uploads are mixes and whole albums, not songs.
                if let d = i.duration, d < 45 || d > 600 { continue }
                score[k, default: 0] += r.weight / (Double(place) + 12).squareRoot()
                if first[k] == nil { first[k] = i; from[k] = n }
            }
        }
        // Two radios agreeing already doubles a score. A new artist gets a push, because finding one is the point.
        let order = score.map { (key: $0.key, value: $0.value * (heard.contains(Artists.key(Artists.first(first[$0.key]!.artist))) ? 1 : 1.35)) }
            .sorted { ($1.value, $0.key) < ($0.value, $1.key) }
        var by: [String: Int] = [:], of: [Int: Int] = [:], out: [String] = []
        let share = max(4, most * 2 / max(1, radios.count))
        // First no artist twice and no single song's radio taking over, then looser when that leaves too few.
        for (artists, part) in [(1, share), (2, share * 2), (2, Int.max)] {
            for (k, _) in order where out.count < most && !out.contains(k) {
                let a = Artists.key(Artists.first(first[k]!.artist)), n = from[k]!
                guard by[a, default: 0] < artists, of[n, default: 0] < part else { continue }
                by[a, default: 0] += 1; of[n, default: 0] += 1; out.append(k)
            }
        }
        return out.compactMap { first[$0] }
    }
}

/// The genres to choose from, and the playlist YouTube Music itself keeps for each. Found on 2026-12-28; a list that fails is replaced by a search.
enum Taste {
    static let lists = [
        ("Brazilian phonk", "n9KufLagQKUCDBLHzH0OQyKEIjYK1RuEM"),
        ("Montagem", "n38QBvlkETFzw_TX8Z7wfA733kKr2vo0o"),
        ("Funk automotivo", "my51CWPqcHGEM296f2sGhVfrfuvMkUk18"),
        ("Drift phonk", "nIDyjgkxsuKb6uQlT3q9eR5tNsW_mKqA8"),
        ("Hip-hop", "kw2wIlEv9llILhO0qoMTLsBBhmjzuibAc"),
        ("Trap", "kc4LIsE0KNO69Yql4rnUIW0xJCBp5d3MM"),
        ("Russian rap", "lPyVFmGuTx1yN9C-fhkKBEJXMdRsyKMb8"),
        ("R&B", "kEtrQFmd2q44rtlNH5ukTHmda2jzWkwO0"),
        ("Pop", "nmS3YoxSwVVQk9lEQJ0UX4ZCjXsW_psU8"),
        ("Rock", "ntzgOvxLlMDmCx8osXT2tfhKYdy6t58hs"),
        ("Classic rock", "ntVGQqCwGzs5WrUiTO6S296YduhDI3GOA"),
        ("Indie rock", "mDjgFurKZ7-JQgQUoNVU0Ydwb_g6oqMvI"),
        ("Alternative", "nEenRIMjjjBx9Qp9Sk17_RD55K7mdQIwg"),
        ("Metal", "nbgFAZAHrA9Wh3i9EGZFjFpBMuJNN_9mU"),
        ("Nu metal", "mRkN4u_vp9wj0JZuVOyJyjUACfjZG_3gI"),
        ("Post-punk", "nZlfIhNnYA93xdkt6JAbK9F2ITGbRC5E0"),
        ("House", "nBrLYLD4uLur0yOG-Ayla-Ig64ZzZcy7A"),
        ("Deep house", "mVvnZOzJPD1C1SqIu44Hwl9AT00fafKNs"),
        ("Techno", "kGkB7EEwai6x7o-GZXQm6SsZOCxkxDIt4"),
        ("Drum and bass", "n24VQSq-J5UBG0hJUFTThmNJZEdWApSUw"),
        ("Synthwave", "mjYpYJsks469XsQGbs2mVQiY9REH231rE"),
        ("Hyperpop", "kPazyVLjdDuNJ_OxrjeXIyMYeKsz7vVAU"),
        ("Lo-fi", "kb7EBi6y3GrtJri4_ZH56Ms786DFEimbM"),
        ("Afrobeats", "n6lXYSVeLdmzko1UVSHLPsBCChx2oxdR0"),
        ("Reggaeton", "mSZppfDVx9sinlQD9WPAR45o8w167M1HQ"),
        ("Latin", "m-H5tH6XKlmMxXlwyUSgwCdGC1dCpaQsk"),
        ("K-pop", "kzUu34SmvpOIGJWGrYF_VNa358J0BO5t4"),
        ("Turkish pop", "nX6UmhaEyaWe200N_vATudKrScwKqiawI"),
        ("Reggae", "lheErTnEXzx41DFOdllzXH0qFOH6I6rbo"),
        ("Soul", "md9QGmtE2Pn3CLaFPcx9AhVuY7CmE2yes"),
        ("Jazz", "m6aBO70zO2mNRnBrz9vLCLyjMf8hsZKeE"),
        ("Blues", "ljVba2Q-nrSeVsdpsZDeZAFwlIu-yPOsc"),
        ("Country", "lrj9qy29eJKUUvkLFw56PiEHq07rDHwkU"),
        ("Classical", "mv1P2oVguxLCIDXavV-jcDG1lQyukfSpo"),
        ("Film scores", "lwuEBboC99qPJNGXs0Um80VvHYNtxSTFg"),
        ("Ambient", "lakC34Al6Kd5kidN8Bq0jpdnGUpIw2ctQ"),
    ]
    static let genres = lists.map(\.0)
    /// Found by typing. YouTube Music is searched for their playlists.
    static let more = ["Acid jazz", "Acoustic", "Afro house", "Amapiano", "Americana", "Anime", "Arabesque", "Arabic pop", "Azerbaijani pop", "Bachata", "Baroque", "Bass house", "Bedroom pop", "Bhangra", "Big band", "Black metal",
        "Bluegrass", "Bolero", "Bollywood", "Boogie", "Boom bap", "Bossa nova", "Breakbeat", "Breakcore", "Britpop", "Celtic", "Chillhop", "Chillout", "Chillwave", "Christian", "City pop", "Cloud rap", "Corridos", "Cumbia", "Dance",
        "Dancehall", "Dark techno", "Darkwave", "Death metal", "Disco", "Doo-wop", "Dream pop", "Drill", "Dub", "Dubstep", "EDM", "Electro swing", "Electronic", "Emo", "Eurobeat", "Eurodance", "Flamenco", "Folk", "French house",
        "French rap", "Funk", "Future bass", "Garage rock", "German rap", "Glam rock", "Gospel", "Gothic rock", "Grime", "Grunge", "Hard rock", "Hardcore punk", "Hardstyle", "Heavy metal", "Indie folk", "Indie pop", "Industrial",
        "Instrumental hip-hop", "Italo disco", "J-pop", "J-rock", "Jazz fusion", "Jersey club", "Jungle", "Kizomba", "Krushclub", "Latin trap", "Liquid drum and bass", "Lounge", "Mariachi", "Math rock", "Meditation", "Melodic techno",
        "Memphis rap", "Merengue", "Metalcore", "Midwest emo", "Minimal techno", "Motown", "Musicals", "Neo soul", "New age", "New wave", "Nu disco", "Opera", "Persian pop", "Phonk", "Piano", "Plugg", "Pop punk", "Post-hardcore",
        "Post-rock", "Power metal", "Progressive house", "Progressive rock", "Psychedelic rock", "Psytrance", "Punk", "Rage rap", "Reggaeton viejo", "Rockabilly", "Russian pop", "Russian rock", "Salsa", "Samba", "Shoegaze", "Ska",
        "Sleep", "Slowcore", "Slowed and reverb", "Smooth jazz", "Soft rock", "Soundcloud rap", "Southern rap", "Surf rock", "Swing", "Synth-pop", "Tango", "Tech house", "Thrash metal", "Trance", "Trip-hop", "Tropical house",
        "Turkish rap", "UK garage", "Ukrainian pop", "Uzbek pop", "Vaporwave", "Video game music", "Vocal trance", "Witch house", "Workout", "World"]
    static func list(_ genre: String) -> String? { lists.first { $0.0 == genre }.map { "RDCLAK5uy_" + $0.1 } }
}
