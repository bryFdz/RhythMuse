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
    var codec: String? = nil
    var sampleRate: Double? = nil
    var bitDepth: Int? = nil
    var bitrate: Int? = nil          // kbps

    var isLossless: Bool {
        ["FLAC", "ALAC", "WAV", "AIFF", "PCM"].contains(codec ?? "")
    }

    var isHiRes: Bool {
        isLossless && ((bitDepth ?? 0) >= 24 || (sampleRate ?? 0) > 48000)
    }

    // Describe el archivo, no la calidad de la grabación original.
    var qualityText: String {
        var parts = [codec ?? (id as NSString).pathExtension.uppercased()]
        if isLossless {
            var detail: [String] = []
            if let bitDepth { detail.append("\(bitDepth) bit") }
            if let sampleRate { detail.append(String(format: "%g kHz", sampleRate / 1000)) }
            if !detail.isEmpty { parts.append(detail.joined(separator: " / ")) }
        } else if let bitrate {
            parts.append("\(bitrate) kbps")
        }
        return parts.joined(separator: " · ")
    }
}

// Cambios hechos en la app; el archivo de audio no se modifica.
struct TrackEdit: Codable {
    var title: String? = nil
    var artist: String? = nil
    var album: String? = nil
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
    var edits: [String: TrackEdit] = [:]
    var recentPlays: [String: [Date]] = [:]     // last 7 days only
    var lastPlayed: [String: Date] = [:]

    init() {}

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        favorites = try c.decodeIfPresent(Set<String>.self, forKey: .favorites) ?? []
        playlists = try c.decodeIfPresent([Playlist].self, forKey: .playlists) ?? []
        history = try c.decodeIfPresent([String].self, forKey: .history) ?? []
        playCounts = try c.decodeIfPresent([String: Int].self, forKey: .playCounts) ?? [:]
        edits = try c.decodeIfPresent([String: TrackEdit].self, forKey: .edits) ?? [:]
        recentPlays = try c.decodeIfPresent([String: [Date]].self, forKey: .recentPlays) ?? [:]
        lastPlayed = try c.decodeIfPresent([String: Date].self, forKey: .lastPlayed) ?? [:]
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
    case audioLab, equalizer, customize, storage, nodes, charts, tilt, sharing
}

// Tracks waiting to be added to a playlist.
struct TrackBatch: Identifiable {
    let id = UUID()
    let trackIDs: [String]
}

// Multiple selection in a song list. `scope` is the list it started in, for "Select all".
struct TrackSelection {
    var ids: Set<String>
    let scope: [String]
    var playlistID: UUID? = nil

    // In list order; anything outside the list goes last.
    var ordered: [String] {
        scope.filter { ids.contains($0) } + ids.subtracting(scope).sorted()
    }

    mutating func toggle(_ id: String) {
        if ids.remove(id) == nil { ids.insert(id) }
    }
}

enum AppTab: Int, CaseIterable {
    case home, search, library, settings
}

@MainActor
final class UIState: ObservableObject {
    @Published var tab: AppTab = .home
    @Published var showPlayer = false
    @Published var importing = false
    @Published var toDelete: [Track] = []
    @Published var addToPlaylist: TrackBatch? = nil
    @Published var selection: TrackSelection? = nil
    @Published var editing: Track? = nil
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

func songCount(_ n: Int) -> String {
    n == 1 ? tr("1 canción") : trf("%d canciones", n)
}

func summaryText(_ tracks: [Track]) -> String {
    let minutes = Int(tracks.reduce(0) { $0 + $1.duration } / 60)
    let count = songCount(tracks.count)
    if minutes < 60 { return "\(count) · \(minutes) min" }
    return "\(count) · \(minutes / 60) h \(minutes % 60) min"
}
