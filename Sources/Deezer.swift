import Foundation
import RhythMuseCore

// Deezer's public search needs no key.
@MainActor
enum Deezer {
    private struct Response: Decodable {
        struct Track: Decodable {
            struct Artist: Decodable { let name: String }
            struct Album: Decodable { let cover_medium: String? }
            let id: Int
            let title: String
            let link: String
            let artist: Artist
            let album: Album?
        }
        struct Failure: Decodable { let message: String }
        let data: [Track]?
        let error: Failure?
    }

    static func search(_ term: String) async throws -> [SongMatch] {
        var components = URLComponents(string: "https://api.deezer.com/search")!
        components.queryItems = [URLQueryItem(name: "q", value: term), URLQueryItem(name: "limit", value: "6")]
        let (data, response) = try await URLSession.shared.data(from: components.url!)
        let code = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard code == 200 else { throw SourceError(text: "Deezer (HTTP \(code))") }
        let found = try JSONDecoder().decode(Response.self, from: data)
        // Deezer reports errors inside a 200 response.
        if let error = found.error { throw SourceError(text: "Deezer: \(error.message)") }
        return (found.data ?? []).map {
            SongMatch(id: String($0.id), title: $0.title, subtitle: $0.artist.name, link: $0.link,
                      thumbnail: URL(string: $0.album?.cover_medium ?? ""))
        }
    }
}
