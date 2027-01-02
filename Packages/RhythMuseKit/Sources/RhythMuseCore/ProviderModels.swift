import Foundation

// What the app knows about a song when it asks a provider for something.
public struct TrackQuery: Equatable, Sendable {
    public var title: String
    public var artist: String
    public var album: String
    public var duration: Double

    public init(title: String, artist: String = "", album: String = "", duration: Double = 0) {
        self.title = title
        self.artist = artist
        self.album = album
        self.duration = duration
    }
}

// One result from a music service. Every source produces these.
public struct SongMatch: Identifiable, Equatable, Sendable {
    public let id: String
    public let title: String
    public let subtitle: String
    public let link: String
    public var thumbnail: URL?

    public init(id: String, title: String, subtitle: String, link: String, thumbnail: URL? = nil) {
        self.id = id
        self.title = title
        self.subtitle = subtitle
        self.link = link
        self.thumbnail = thumbnail
    }
}

public struct SourceError: LocalizedError, Sendable {
    public let text: String
    public var errorDescription: String? { text }

    public init(text: String) {
        self.text = text
    }
}

public struct CoverResult: Identifiable, Hashable, Sendable {
    public let id: String
    public let title: String
    public let thumbnail: URL?
    public let full: URL?

    public init(id: String, title: String, thumbnail: URL?, full: URL?) {
        self.id = id
        self.title = title
        self.thumbnail = thumbnail
        self.full = full
    }
}

public struct ChartSong: Identifiable, Codable, Sendable {
    public let id: String
    public let name: String
    public let artistName: String
    public var artworkUrl100: String?
    public var url: String?

    // The same release can have different ids in different stores.
    public var key: String { (name + "|" + artistName).lowercased() }

    public init(id: String, name: String, artistName: String, artworkUrl100: String? = nil, url: String? = nil) {
        self.id = id
        self.name = name
        self.artistName = artistName
        self.artworkUrl100 = artworkUrl100
        self.url = url
    }
}

public struct LyricsAnswer: Equatable, Sendable {
    public var text: String
    public var synced: Bool

    public init(text: String, synced: Bool) {
        self.text = text
        self.synced = synced
    }
}

public struct ShareDestination: Identifiable, Equatable, Sendable {
    public let id: String
    public let title: String

    public init(id: String, title: String) {
        self.id = id
        self.title = title
    }
}

public enum SendOutcome: Equatable, Sendable {
    case sent, queued
}
