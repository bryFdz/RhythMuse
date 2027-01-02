import Foundation
import RhythMuseCore

// Copies picked songs, lyrics and folders into the library. The originals are not touched.
public struct SongImporter {
    private let folders: MusicFolders
    private var fm: FileManager { .default }

    public init(folders: MusicFolders) {
        self.folders = folders
    }

    // Returns how many files should have been copied and could not.
    public func importItems(_ urls: [URL]) -> Int {
        var renamed: [String: URL] = [:]      // source path without extension -> new name of that song
        var failed = 0
        for url in lyricsLast(urls) {
            var isDir: ObjCBool = false
            fm.fileExists(atPath: url.path, isDirectory: &isDir)
            let destination = folders.music.appendingPathComponent(url.lastPathComponent)
            if isDir.boolValue {
                copyFolder(url, to: destination, renamed: &renamed, failed: &failed)
            } else if !copyIfMissing(url, to: destination, renamed: &renamed) {
                failed += 1
            }
        }
        return failed
    }

    // Songs go first, so lyrics can follow a song that had to be renamed.
    private func lyricsLast(_ urls: [URL]) -> [URL] {
        urls.filter { $0.pathExtension.lowercased() != "lrc" } + urls.filter { $0.pathExtension.lowercased() == "lrc" }
    }

    private func copyFolder(_ source: URL, to destination: URL, renamed: inout [String: URL], failed: inout Int) {
        try? fm.createDirectory(at: destination, withIntermediateDirectories: true)
        guard let items = try? fm.contentsOfDirectory(at: source, includingPropertiesForKeys: [.isDirectoryKey]) else {
            failed += 1
            return
        }
        for item in lyricsLast(items) {
            let target = destination.appendingPathComponent(item.lastPathComponent)
            if (try? item.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory == true {
                copyFolder(item, to: target, renamed: &renamed, failed: &failed)
            } else if !copyIfMissing(item, to: target, renamed: &renamed) {
                failed += 1
            }
        }
    }

    // False only when the file should have been copied and could not.
    private func copyIfMissing(_ source: URL, to destination: URL, renamed: inout [String: URL]) -> Bool {
        let isLyrics = source.pathExtension.lowercased() == "lrc"
        guard MusicFolders.isAudio(source) || isLyrics else { return true }
        var destination = destination
        if isLyrics, let song = renamed[source.deletingPathExtension().path] {
            destination = song.deletingPathExtension().appendingPathExtension("lrc")
        }
        var target = isLyrics ? folders.lyricsDestination(forMusic: destination) : destination
        do {
            try fm.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
            if isLyrics {
                // The lyrics already in the library win; a second copy would match no song.
                if !fm.fileExists(atPath: target.path) { try fm.copyItem(at: source, to: target) }
                return true
            }
            // Same name: keep both, unless it is the very same file imported again.
            target = copyName(for: source, preferred: target)
            if !fm.fileExists(atPath: target.path) { try fm.copyItem(at: source, to: target) }
            if target != destination { renamed[source.deletingPathExtension().path] = target }
            return true
        } catch {
            return false
        }
    }

    // The first name that is free, or the one where an identical file already is.
    private func copyName(for source: URL, preferred: URL) -> URL {
        var candidate = preferred
        var number = 2
        while fm.fileExists(atPath: candidate.path) {
            if fm.contentsEqual(atPath: source.path, andPath: candidate.path) { break }
            let name = preferred.deletingPathExtension().lastPathComponent + " \(number)"
            candidate = preferred.deletingLastPathComponent().appendingPathComponent(name)
                .appendingPathExtension(preferred.pathExtension)
            number += 1
        }
        return candidate
    }
}
