import Foundation
import RhythMuseCore

// Spotify Web API with the user's own app (client credentials). Spotify only allows it to
// Premium accounts, so without keys the node sends a link to the search inside Spotify.
@MainActor
enum Spotify {
    private struct Token: Decodable { let access_token: String; let expires_in: Int }
    private struct Response: Decodable {
        struct Tracks: Decodable { let items: [Track] }
        struct Track: Decodable {
            struct Artist: Decodable { let name: String }
            struct Image: Decodable { let url: String }
            struct Album: Decodable { let images: [Image] }
            struct Links: Decodable { let spotify: String }
            let id: String
            let name: String
            let artists: [Artist]
            let album: Album?
            let external_urls: Links
        }
        let tracks: Tracks
    }

    private static var token: (value: String, owner: String, expires: Date)? = nil

    static func search(_ term: String) async throws -> [SongMatch] {
        guard Keys.hasSpotify else { return searchLink(term) }
        var components = URLComponents(string: "https://api.spotify.com/v1/search")!
        components.queryItems = [URLQueryItem(name: "q", value: term), URLQueryItem(name: "type", value: "track"),
                                 URLQueryItem(name: "limit", value: "6")]
        var request = URLRequest(url: components.url!)
        let bearer = try await accessToken()
        request.setValue("Bearer \(bearer)", forHTTPHeaderField: "Authorization")
        let data = try await load(request)
        return try JSONDecoder().decode(Response.self, from: data).tracks.items.map {
            SongMatch(id: $0.id, title: $0.name, subtitle: $0.artists.map(\.name).joined(separator: ", "),
                      link: $0.external_urls.spotify, thumbnail: URL(string: $0.album?.images.last?.url ?? ""))
        }
    }

    private static func searchLink(_ term: String) -> [SongMatch] {
        var allowed = CharacterSet.alphanumerics
        allowed.insert(charactersIn: "-._~")
        let words = term.addingPercentEncoding(withAllowedCharacters: allowed) ?? ""
        return [SongMatch(id: "search", title: tr("Búsqueda en Spotify"), subtitle: term,
                          link: "https://open.spotify.com/search/\(words)")]
    }

    private static func accessToken() async throws -> String {
        let pair = "\(Keys.spotifyID):\(Keys.spotifySecret)"
        if let token, token.owner == pair, token.expires > Date() { return token.value }
        var request = URLRequest(url: URL(string: "https://accounts.spotify.com/api/token")!)
        request.httpMethod = "POST"
        request.setValue("Basic \(Data(pair.utf8).base64EncodedString())", forHTTPHeaderField: "Authorization")
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        request.httpBody = Data("grant_type=client_credentials".utf8)
        let body = try await load(request)
        let fresh = try JSONDecoder().decode(Token.self, from: body)
        token = (fresh.access_token, pair, Date().addingTimeInterval(Double(fresh.expires_in - 60)))
        return fresh.access_token
    }

    private static func load(_ request: URLRequest) async throws -> Data {
        let (data, response) = try await URLSession.shared.data(for: request)
        let code = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard code == 200 else {
            let reason = String(decoding: data.prefix(200), as: UTF8.self)
            throw SourceError(text: "Spotify (HTTP \(code)) \(reason)")
        }
        return data
    }
}
