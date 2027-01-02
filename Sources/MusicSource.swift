import Foundation
import RhythMuseCore

// Each service lives in its own file; a new one only needs a node kind and a case here.
@MainActor
enum MusicSource {
    static func search(_ kind: NodeKind, _ term: String) async throws -> [SongMatch] {
        switch kind {
        case .spotify: return try await Spotify.search(term)
        case .deezer: return try await Deezer.search(term)
        default: return try await YouTube.search(term)
        }
    }
}
