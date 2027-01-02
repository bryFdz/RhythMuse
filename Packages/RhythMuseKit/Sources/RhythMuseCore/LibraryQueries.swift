import Foundation

// What the screens list, computed from the songs and the saved data.
public enum LibraryQueries {
    // The tags from the file with the changes made in the app, sorted by title.
    public static func edited(_ raw: some Sequence<Track>, edits: [String: TrackEdit]) -> [Track] {
        raw.map { original -> Track in
            guard let edit = edits[original.id] else { return original }
            var track = original
            if let title = edit.title { track.title = title }
            if let artist = edit.artist { track.artist = artist }
            if let album = edit.album { track.album = album }
            if let genre = edit.genre { track.genre = genre }
            return track
        }
        .sorted { $0.title.localizedCaseInsensitiveCompare($1.title) == .orderedAscending }
    }

    // Most played in the last 7 days, the latest play breaking ties.
    public static func weekTop(_ tracks: [Track], data: UserData, now: Date = Date()) -> [Track] {
        let week = data.recentPlays.mapValues { $0.filter { now.timeIntervalSince($0) < 7 * 86400 } }
            .filter { !$0.value.isEmpty }
        return tracks.filter { week[$0.id] != nil }.sorted {
            let a = week[$0.id] ?? [], b = week[$1.id] ?? []
            return a.count != b.count ? a.count > b.count : (a.max() ?? now) > (b.max() ?? now)
        }
    }

    // Songs not heard for two weeks, starting with a different one each day.
    // Ones you have played or marked as favorite come before the rest.
    public static func rediscover(_ tracks: [Track], data: UserData, now: Date = Date()) -> [Track] {
        let old = now.addingTimeInterval(-14 * 86400)
        let latest = Set(data.history.prefix(20))
        let forgotten = tracks.filter {
            !latest.contains($0.id) && (data.lastPlayed[$0.id] ?? .distantPast) < old
        }
        let known = forgotten.filter { data.playCounts[$0.id] != nil || data.favorites.contains($0.id) }
        let pool = (known.isEmpty ? forgotten.filter { $0.added < old } : known).sorted { $0.id < $1.id }
        guard !pool.isEmpty else { return [] }
        let start = Int(now.timeIntervalSince1970 / 86400) % pool.count
        return Array(pool[start...] + pool[..<start])
    }

    public static func recentlyAdded(_ tracks: [Track]) -> [Track] { tracks.sorted { $0.added > $1.added } }

    public static func mostPlayed(_ tracks: [Track], data: UserData) -> [Track] {
        tracks.filter { (data.playCounts[$0.id] ?? 0) > 0 }
            .sorted { (data.playCounts[$0.id] ?? 0) > (data.playCounts[$1.id] ?? 0) }
    }

    public static func groups(_ tracks: [Track], by key: (Track) -> String) -> [TrackGroup] {
        Dictionary(grouping: tracks, by: key)
            .map { TrackGroup(name: $0.key, tracks: $0.value) }
            .sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }
}
