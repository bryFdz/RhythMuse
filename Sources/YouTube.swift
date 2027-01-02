import Foundation
import RhythMuseCore

// Official YouTube Data API with the user's own key. Each search uses one of the 100 daily ones.
@MainActor
enum YouTube {
    private struct Response: Decodable {
        struct Item: Decodable {
            struct ID: Decodable { let videoId: String? }
            struct Snippet: Decodable { let title: String; let channelTitle: String }
            let id: ID
            let snippet: Snippet
        }
        let items: [Item]
    }
    private struct Failure: Decodable {
        struct Body: Decodable { let message: String }
        let error: Body
    }
    private static var cache: [String: [SongMatch]] = [:]

    static func search(_ term: String) async throws -> [SongMatch] {
        if let saved = cache[term] { return saved }
        var components = URLComponents(string: "https://www.googleapis.com/youtube/v3/search")!
        components.queryItems = [
            URLQueryItem(name: "part", value: "snippet"), URLQueryItem(name: "type", value: "video"),
            URLQueryItem(name: "videoCategoryId", value: "10"), URLQueryItem(name: "maxResults", value: "6"),
            URLQueryItem(name: "q", value: term), URLQueryItem(name: "key", value: Keys.youtube)
        ]
        var request = URLRequest(url: components.url!)
        // Needed only if the key is restricted to this app.
        request.setValue(Bundle.main.bundleIdentifier, forHTTPHeaderField: "X-Ios-Bundle-Identifier")
        let (data, response) = try await URLSession.shared.data(for: request)
        let code = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard code == 200 else {
            let reason = (try? JSONDecoder().decode(Failure.self, from: data))?.error.message ?? ""
            throw SourceError(text: "YouTube (HTTP \(code)) \(plain(reason))")
        }
        let found = try JSONDecoder().decode(Response.self, from: data).items.compactMap { item in
            item.id.videoId.map {
                // Plain youtube.com: iOS sends music.youtube.com to the App Store when the app is missing.
                SongMatch(id: $0, title: plain(item.snippet.title), subtitle: plain(item.snippet.channelTitle),
                          link: "https://www.youtube.com/watch?v=\($0)",
                          thumbnail: URL(string: "https://i.ytimg.com/vi/\($0)/mqdefault.jpg"))
            }
        }
        // "Artist - Topic" channels hold the official audio that YouTube Music plays.
        let official = { (match: SongMatch) in match.subtitle.hasSuffix(" - Topic") }
        let sorted = found.filter(official) + found.filter { !official($0) }
        cache[term] = sorted
        return sorted
    }

    // The API returns HTML entities and tags.
    private static func plain(_ text: String) -> String {
        var result = text.replacingOccurrences(of: "<[^>]+>", with: "", options: .regularExpression)
        for (entity, character) in [("&#39;", "'"), ("&quot;", "\""), ("&lt;", "<"), ("&gt;", ">"), ("&amp;", "&")] {
            result = result.replacingOccurrences(of: entity, with: character)
        }
        return result
    }
}
