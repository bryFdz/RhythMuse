import Foundation

// The user's own keys, typed inside the app and kept only on the phone (never in the repository).
enum Keys {
    static var youtube: String { read("youtubeKey") }
    static var apiID: Int { Int(read("telegramApiId")) ?? 0 }
    static var apiHash: String { read("telegramApiHash") }
    static var hasTelegram: Bool { apiID > 0 && !apiHash.isEmpty }

    static var spotifyID: String { read("spotifyClientId") }
    static var spotifySecret: String { read("spotifyClientSecret") }
    static var hasSpotify: Bool { !spotifyID.isEmpty && !spotifySecret.isEmpty }

    static func read(_ name: String) -> String {
        (UserDefaults.standard.string(forKey: name) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
