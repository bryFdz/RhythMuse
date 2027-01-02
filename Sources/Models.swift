import Foundation
import RhythMuseCore
import SwiftUI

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
