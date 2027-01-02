import Foundation
import RhythMuseCore

public struct Backup: Codable {
    public static let currentVersion = 1
    public var version = Backup.currentVersion
    public var data: UserData
    public var covers: [String: Data] = [:]
    public var lyrics: [String: String] = [:]

    public init(data: UserData) {
        self.data = data
    }

    // Nil for anything that is not a backup of a version this app knows.
    public static func decode(_ bytes: Data) -> Backup? {
        guard let backup = try? JSONDecoder().decode(Backup.self, from: bytes),
              backup.version == currentVersion else { return nil }
        return backup
    }

    public static func make(data: UserData, trackIDs: [String],
                            coverURL: (String) -> URL, lyricsURL: (String) -> URL) -> Backup {
        var backup = Backup(data: data)
        for id in trackIDs {
            if let cover = try? Data(contentsOf: coverURL(id)) { backup.covers[id] = cover }
            if let bytes = try? Data(contentsOf: lyricsURL(id)) {
                let text = String(data: bytes, encoding: .utf8) ?? String(data: bytes, encoding: .isoLatin1)
                if let text { backup.lyrics[id] = text }
            }
        }
        return backup
    }

    // The same song may live in another folder now: a unique file name is enough to find it.
    private static func matcher(_ known: Set<String>) -> (String) -> String {
        let byName = Dictionary(grouping: known) { ($0 as NSString).lastPathComponent }
        return { id in
            if known.contains(id) { return id }
            let same = byName[(id as NSString).lastPathComponent] ?? []
            return same.count == 1 ? same[0] : id
        }
    }

    // Combines the backup with what is already there; nothing is removed.
    public func merged(into current: UserData, knownIDs: Set<String>) -> UserData {
        let match = Backup.matcher(knownIDs)
        var merged = current
        merged.favorites.formUnion(data.favorites.map(match))
        for var list in data.playlists {
            list.trackIDs = list.trackIDs.map(match)
            if let i = merged.playlists.firstIndex(where: { $0.id == list.id }) {
                let extra = list.trackIDs.filter { !merged.playlists[i].trackIDs.contains($0) }
                merged.playlists[i].trackIDs += extra
            } else {
                merged.playlists.append(list)
            }
        }
        for id in data.history.map(match) where !merged.history.contains(id) {
            merged.history.append(id)
        }
        merged.history = Array(merged.history.prefix(100))
        for (id, count) in data.playCounts {
            let key = match(id)
            merged.playCounts[key] = max(merged.playCounts[key] ?? 0, count)
        }
        for (id, dates) in data.recentPlays {
            let key = match(id)
            merged.recentPlays[key] = Array(Set((merged.recentPlays[key] ?? []) + dates)).sorted()
        }
        for (id, date) in data.lastPlayed {
            let key = match(id)
            merged.lastPlayed[key] = max(merged.lastPlayed[key] ?? date, date)
        }
        for (id, edit) in data.edits where merged.edits[match(id)] == nil {
            merged.edits[match(id)] = edit
        }
        return merged
    }

    // Writes covers and lyrics that are missing and then saves the merged data. If anything
    // fails, the files created here are removed and the error is passed on.
    public func restore(into current: UserData, knownIDs: Set<String>,
                        coverURL: (String) -> URL, lyricsURL: (String) -> URL,
                        save: (UserData) throws -> Void) throws -> UserData {
        let match = Backup.matcher(knownIDs)
        let fm = FileManager.default
        var pending: [(URL, Data)] = []
        for (id, cover) in covers where !fm.fileExists(atPath: coverURL(match(id)).path) {
            // Also for songs not copied yet: the cover applies when they arrive.
            pending.append((coverURL(match(id)), cover))
        }
        for (id, text) in lyrics {
            let key = match(id)
            guard knownIDs.contains(key) else { continue }
            let target = lyricsURL(key)
            if !fm.fileExists(atPath: target.path) { pending.append((target, Data(text.utf8))) }
        }

        let result = merged(into: current, knownIDs: knownIDs)
        var created: [URL] = []
        do {
            for (target, bytes) in pending {
                let existed = fm.fileExists(atPath: target.path)
                try fm.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
                try bytes.write(to: target, options: .atomic)
                if !existed { created.append(target) }
            }
            try save(result)
        } catch {
            for url in created { try? fm.removeItem(at: url) }
            throw error
        }
        return result
    }
}
