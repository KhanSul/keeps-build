import Foundation

/// Something that went wrong, in words for the person. `final` means trying again will not help.
struct Trouble: LocalizedError {
    var text: String
    var final = false
    var offline = false
    /// YouTube wants fewer requests, so everything should wait, not only this song.
    var busy = false
    var errorDescription: String? { text }
}
