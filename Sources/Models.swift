import Foundation
import SwiftUI

struct Track: Identifiable, Codable, Hashable {
    let id: String          // ruta relativa dentro de Documents
    var title: String
    var artist: String
    var album: String
    var duration: Double
    var added: Date
    var genre: String? = nil
}

struct Playlist: Identifiable, Codable {
    var id = UUID()
    var name: String
    var trackIDs: [String] = []
}

// Decodifica campo por campo para no perder favoritos ni listas de la versión anterior.
struct UserData: Codable {
    var favorites: Set<String> = []
    var playlists: [Playlist] = []
    var history: [String] = []
    var playCounts: [String: Int] = [:]

    init() {}

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        favorites = try c.decodeIfPresent(Set<String>.self, forKey: .favorites) ?? []
        playlists = try c.decodeIfPresent([Playlist].self, forKey: .playlists) ?? []
        history = try c.decodeIfPresent([String].self, forKey: .history) ?? []
        playCounts = try c.decodeIfPresent([String: Int].self, forKey: .playCounts) ?? [:]
    }
}

struct TrackGroup: Identifiable {
    let name: String
    let tracks: [Track]
    var id: String { name }
}

enum Route: Hashable {
    case allSongs, liked, history, topPlayed, recentlyAdded
    case playlist(UUID)
    case album(String)
    case artist(String)
    case genre(String)
    case audioLab, equalizer, customize, storage
}

enum AppTab: Int, CaseIterable {
    case home, search, library, settings
}

@MainActor
final class UIState: ObservableObject {
    @Published var tab: AppTab = .home
    @Published var showPlayer = false
    @Published var importing = false
    @Published var toDelete: Track? = nil
    @Published var addToPlaylist: Track? = nil
    @Published var pending: Route? = nil
    @Published var reselect = 0

    func go(to route: Route) {
        showPlayer = false
        pending = route
    }
}

func timeText(_ seconds: Double) -> String {
    guard seconds.isFinite, seconds > 0 else { return "0:00" }
    let s = Int(seconds)
    return String(format: "%d:%02d", s / 60, s % 60)
}

func summaryText(_ tracks: [Track]) -> String {
    let minutes = Int(tracks.reduce(0) { $0 + $1.duration } / 60)
    let count = tracks.count == 1 ? "1 canción" : "\(tracks.count) canciones"
    if minutes < 60 { return "\(count) · \(minutes) min" }
    return "\(count) · \(minutes / 60) h \(minutes % 60) min"
}
