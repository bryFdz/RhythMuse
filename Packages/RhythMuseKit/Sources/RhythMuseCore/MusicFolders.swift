import Foundation

// Files app layout: Documents/Music holds the songs and Documents/Lyrics mirrors its folders.
// A track id is its path inside Music, so ids match the ones saved before this layout.
public struct MusicFolders: Sendable {
    public static let audioExtensions: Set<String> = ["mp3", "m4a", "aac", "flac", "wav", "aif", "aiff", "caf"]

    public let documents: URL

    public init(documents: URL) {
        self.documents = documents
    }

    public var music: URL { documents.appendingPathComponent("Music", isDirectory: true) }
    public var lyrics: URL { documents.appendingPathComponent("Lyrics", isDirectory: true) }

    public static func isAudio(_ url: URL) -> Bool { audioExtensions.contains(url.pathExtension.lowercased()) }

    public func url(forID id: String) -> URL { music.appendingPathComponent(id) }

    public func lyricsURL(forID id: String) -> URL {
        lyrics.appendingPathComponent(id).deletingPathExtension().appendingPathExtension("lrc")
    }

    public func lyricsDestination(forMusic url: URL) -> URL { lyricsURL(forID: relativePath(url)) }

    public func relativePath(_ url: URL) -> String {
        // A file that is not there yet cannot be resolved; one built from `music` needs no resolving.
        let parts = url.pathComponents, prefix = music.pathComponents
        if !FileManager.default.fileExists(atPath: url.path), parts.starts(with: prefix) {
            return parts.dropFirst(prefix.count).joined(separator: "/")
        }
        let base = music.resolvingSymlinksInPath().pathComponents.count
        return url.resolvingSymlinksInPath().pathComponents.dropFirst(base).joined(separator: "/")
    }

    public func audioFiles() -> [URL] {
        guard let walker = FileManager.default.enumerator(at: music, includingPropertiesForKeys: nil,
                                                          options: [.skipsHiddenFiles]) else { return [] }
        return walker.compactMap { $0 as? URL }.filter(MusicFolders.isAudio)
    }
}
