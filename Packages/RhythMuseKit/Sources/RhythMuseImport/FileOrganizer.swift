import Foundation
import RhythMuseCore

// Puts whatever was copied with the Files app into Music and Lyrics.
// Nothing is overwritten with different content; clashes get a numbered name.
public struct FileOrganizer {
    private let folders: MusicFolders
    private var fm: FileManager { .default }

    public init(folders: MusicFolders) {
        self.folders = folders
    }

    // One time only: a user folder called Music or Lyrics must end up inside the new Music folder,
    // so the ids of the songs in it ("Music/song.mp3") stay the same.
    public func migrateLayout() {
        var parked: [(URL, String)] = []
        for name in ["Music", "Lyrics"] {
            let folder = folders.documents.appendingPathComponent(name, isDirectory: true)
            guard files(in: folder).contains(where: MusicFolders.isAudio) else { continue }
            let temporary = folders.documents.appendingPathComponent("migrating-" + name, isDirectory: true)
            if (try? fm.moveItem(at: folder, to: temporary)) != nil { parked.append((temporary, name)) }
        }
        try? fm.createDirectory(at: folders.music, withIntermediateDirectories: true)
        for (temporary, name) in parked {
            try? fm.moveItem(at: temporary, to: folders.music.appendingPathComponent(name, isDirectory: true))
        }
    }

    // Runs before every scan.
    public func organize() {
        for folder in [folders.music, folders.lyrics] {
            try? fm.createDirectory(at: folder, withIntermediateDirectories: true)
        }
        // Loose items at the top level (copied with the Files app) and iOS's Inbox.
        for item in contents(of: folders.documents) where !["Music", "Lyrics"].contains(item.lastPathComponent) {
            if item.lastPathComponent == "Inbox" {
                for inner in contents(of: item) { file(inner, into: folders.music.appendingPathComponent(inner.lastPathComponent)) }
            } else {
                file(item, into: folders.music.appendingPathComponent(item.lastPathComponent))
            }
        }
        // Lyrics left next to a song.
        for url in files(in: folders.music) where url.pathExtension.lowercased() == "lrc" {
            placeLyrics(url, at: folders.lyricsDestination(forMusic: url))
        }
    }

    // Moves a file or folder into the Music tree, merging folders. Files that are neither
    // audio nor lyrics stay where they are.
    private func file(_ source: URL, into target: URL) {
        var isDir: ObjCBool = false
        guard fm.fileExists(atPath: source.path, isDirectory: &isDir) else { return }
        if isDir.boolValue {
            for inner in contents(of: source) { file(inner, into: target.appendingPathComponent(inner.lastPathComponent)) }
            if (try? fm.contentsOfDirectory(atPath: source.path))?.isEmpty == true { try? fm.removeItem(at: source) }
            return
        }
        if source.pathExtension.lowercased() == "lrc" {
            placeLyrics(source, at: folders.lyricsDestination(forMusic: target))
        } else if MusicFolders.isAudio(source) {
            try? fm.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
            if fm.contentsEqual(atPath: source.path, andPath: target.path) {
                try? fm.removeItem(at: source)      // exact copy already in the library
            } else {
                try? fm.moveItem(at: source, to: freeName(for: target))
            }
        }
    }

    // A newer .lrc replaces the old one, because copying it again means the user wants it.
    private func placeLyrics(_ source: URL, at target: URL) {
        try? fm.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
        if fm.fileExists(atPath: target.path) {
            guard modified(source) > modified(target) else { return }
            try? fm.removeItem(at: target)
        }
        try? fm.moveItem(at: source, to: target)
    }

    private func modified(_ url: URL) -> Date {
        (try? url.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate ?? .distantPast
    }

    private func freeName(for url: URL) -> URL {
        var candidate = url
        var number = 2
        while fm.fileExists(atPath: candidate.path) {
            let name = url.deletingPathExtension().lastPathComponent + " \(number)"
            candidate = url.deletingLastPathComponent().appendingPathComponent(name).appendingPathExtension(url.pathExtension)
            number += 1
        }
        return candidate
    }

    private func contents(of folder: URL) -> [URL] {
        (try? fm.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles])) ?? []
    }

    private func files(in folder: URL) -> [URL] {
        guard let walker = fm.enumerator(at: folder, includingPropertiesForKeys: [.isRegularFileKey],
                                         options: [.skipsHiddenFiles]) else { return [] }
        return walker.compactMap { $0 as? URL }
            .filter { (try? $0.resourceValues(forKeys: [.isRegularFileKey]))?.isRegularFile == true }
    }
}
