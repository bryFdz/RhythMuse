import Foundation
import RhythMuseCore

public struct StorageUse: Sendable {
    public var music: Int64 = 0
    public var lyrics: Int64 = 0
    public var covers: Int64 = 0
    public var free: Int64 = 0

    public init() {}

    public static func measure(documents: URL, covers: URL) -> StorageUse {
        let fm = FileManager.default
        var use = StorageUse()
        if let walker = fm.enumerator(at: documents, includingPropertiesForKeys: [.fileSizeKey]) {
            for case let file as URL in walker {
                let size = Int64((try? file.resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? 0)
                if file.pathExtension.lowercased() == "lrc" { use.lyrics += size } else { use.music += size }
            }
        }
        let art = (try? fm.contentsOfDirectory(at: covers, includingPropertiesForKeys: [.fileSizeKey])) ?? []
        for file in art {
            use.covers += Int64((try? file.resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? 0)
        }
        #if os(iOS)
        let values = try? documents.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey])
        use.free = values?.volumeAvailableCapacityForImportantUsage ?? 0
        #endif
        return use
    }
}

public enum SongFiles {
    public static func writeLyrics(_ bytes: Data, to target: URL) -> Bool {
        do {
            try FileManager.default.createDirectory(at: target.deletingLastPathComponent(),
                                                    withIntermediateDirectories: true)
            try bytes.write(to: target, options: .atomic)
            return true
        } catch {
            return false
        }
    }

    // Removes songs with their lyrics. A .lrc shared with a song that stays
    // (same name, other format) is kept.
    public static func delete(_ ids: Set<String>, keeping remaining: [String], folders: MusicFolders) {
        let fm = FileManager.default
        let stillUsed = Set(remaining.map { folders.lyricsURL(forID: $0) })
        for id in ids {
            try? fm.removeItem(at: folders.url(forID: id))
            let lyrics = folders.lyricsURL(forID: id)
            if !stillUsed.contains(lyrics) { try? fm.removeItem(at: lyrics) }
        }
    }
}
