import Foundation

public struct Track: Identifiable, Codable, Hashable, Sendable {
    public let id: String          // ruta relativa dentro de Documents
    public var title: String
    public var artist: String
    public var album: String
    public var duration: Double
    public var added: Date
    public var genre: String? = nil
    public var codec: String? = nil
    public var sampleRate: Double? = nil
    public var bitDepth: Int? = nil
    public var bitrate: Int? = nil          // kbps

    public var isLossless: Bool {
        ["FLAC", "ALAC", "WAV", "AIFF", "PCM"].contains(codec ?? "")
    }

    public var isHiRes: Bool {
        isLossless && ((bitDepth ?? 0) >= 24 || (sampleRate ?? 0) > 48000)
    }

    // Describe el archivo, no la calidad de la grabación original.
    public var qualityText: String {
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

    public init(id: String, title: String, artist: String, album: String, duration: Double, added: Date,
                genre: String? = nil, codec: String? = nil, sampleRate: Double? = nil,
                bitDepth: Int? = nil, bitrate: Int? = nil) {
        self.id = id
        self.title = title
        self.artist = artist
        self.album = album
        self.duration = duration
        self.added = added
        self.genre = genre
        self.codec = codec
        self.sampleRate = sampleRate
        self.bitDepth = bitDepth
        self.bitrate = bitrate
    }
}

// Cambios hechos en la app; el archivo de audio no se modifica.
public struct TrackEdit: Codable, Sendable {
    public var title: String? = nil
    public var artist: String? = nil
    public var album: String? = nil
    public var genre: String? = nil

    public init(title: String? = nil, artist: String? = nil, album: String? = nil, genre: String? = nil) {
        self.title = title
        self.artist = artist
        self.album = album
        self.genre = genre
    }
}

public struct Playlist: Identifiable, Codable, Sendable {
    public var id = UUID()
    public var name: String
    public var trackIDs: [String] = []

    public init(id: UUID = UUID(), name: String, trackIDs: [String] = []) {
        self.id = id
        self.name = name
        self.trackIDs = trackIDs
    }
}

// Decodifica campo por campo para no perder favoritos ni listas de la versión anterior.
public struct UserData: Codable, Sendable {
    public var favorites: Set<String> = []
    public var playlists: [Playlist] = []
    public var history: [String] = []
    public var playCounts: [String: Int] = [:]
    public var edits: [String: TrackEdit] = [:]
    public var recentPlays: [String: [Date]] = [:]     // last 7 days only
    public var lastPlayed: [String: Date] = [:]

    public init() {}

    public init(from decoder: Decoder) throws {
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

public struct TrackGroup: Identifiable, Sendable {
    public let name: String
    public let tracks: [Track]
    public var id: String { name }

    public init(name: String, tracks: [Track]) {
        self.name = name
        self.tracks = tracks
    }
}
