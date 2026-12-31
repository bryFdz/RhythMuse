import Foundation

// One result from a music service. Every source node produces these.
struct SongMatch: Identifiable, Equatable {
    let id: String
    let title: String
    let subtitle: String
    let link: String
    var thumbnail: URL? = nil
}

struct SourceError: LocalizedError {
    let text: String
    var errorDescription: String? { text }
}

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
