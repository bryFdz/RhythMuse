import Foundation

// Changes to favorites, playlists, history and edits. Saving is the caller's job.
// The ones returning Bool say whether anything was there to change.
public extension UserData {
    // True when it ended up as a favorite.
    @discardableResult
    mutating func toggleFavorite(_ id: String) -> Bool {
        let added = favorites.remove(id) == nil
        if added { favorites.insert(id) }
        return added
    }

    mutating func setFavorite(_ ids: [String], _ favorite: Bool) {
        if favorite { favorites.formUnion(ids) } else { favorites.subtract(ids) }
    }

    @discardableResult
    mutating func createPlaylist(_ name: String, with trackIDs: [String] = []) -> Bool {
        let clean = name.trimmingCharacters(in: .whitespaces)
        guard !clean.isEmpty else { return false }
        var list = Playlist(name: clean)
        list.trackIDs = trackIDs
        playlists.append(list)
        return true
    }

    @discardableResult
    mutating func renamePlaylist(_ id: UUID, to name: String) -> Bool {
        let clean = name.trimmingCharacters(in: .whitespaces)
        guard !clean.isEmpty, let i = playlists.firstIndex(where: { $0.id == id }) else { return false }
        playlists[i].name = clean
        return true
    }

    mutating func deletePlaylist(_ id: UUID) {
        playlists.removeAll { $0.id == id }
    }

    @discardableResult
    mutating func addToPlaylist(_ ids: [String], _ playlistID: UUID) -> Bool {
        guard let i = playlists.firstIndex(where: { $0.id == playlistID }) else { return false }
        let present = Set(playlists[i].trackIDs)
        playlists[i].trackIDs += ids.filter { !present.contains($0) }
        return true
    }

    @discardableResult
    mutating func removeFromPlaylist(_ ids: Set<String>, _ playlistID: UUID) -> Bool {
        guard let i = playlists.firstIndex(where: { $0.id == playlistID }) else { return false }
        playlists[i].trackIDs.removeAll { ids.contains($0) }
        return true
    }

    // History keeps the last 100 songs; dated plays keep the last 7 days.
    mutating func registerPlay(_ id: String, at now: Date = Date()) {
        history.removeAll { $0 == id }
        history.insert(id, at: 0)
        if history.count > 100 { history.removeLast(history.count - 100) }
        playCounts[id, default: 0] += 1
        lastPlayed[id] = now
        recentPlays = recentPlays.mapValues { $0.filter { now.timeIntervalSince($0) < 7 * 86400 } }
            .filter { !$0.value.isEmpty }
        recentPlays[id, default: []].append(now)
    }

    // Drops everything about songs that were deleted.
    mutating func forget(_ ids: Set<String>) {
        favorites.subtract(ids)
        history.removeAll { ids.contains($0) }
        for id in ids {
            playCounts[id] = nil
            recentPlays[id] = nil
            lastPlayed[id] = nil
            edits[id] = nil
        }
        for i in playlists.indices { playlists[i].trackIDs.removeAll { ids.contains($0) } }
    }

    // Only what differs from the file's own tags is kept.
    mutating func setEdit(for original: Track, title: String, artist: String, album: String, genre: String) {
        func changed(_ value: String, from original: String) -> String? {
            let clean = value.trimmingCharacters(in: .whitespacesAndNewlines)
            return clean.isEmpty || clean == original ? nil : clean
        }
        let edit = TrackEdit(title: changed(title, from: original.title),
                             artist: changed(artist, from: original.artist),
                             album: changed(album, from: original.album),
                             genre: changed(genre, from: original.genre ?? ""))
        let empty = edit.title == nil && edit.artist == nil && edit.album == nil && edit.genre == nil
        edits[original.id] = empty ? nil : edit
    }
}
