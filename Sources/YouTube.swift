import Foundation

struct YouTubeMatch: Identifiable, Equatable {
    let id: String
    let title: String
    let channel: String

    // Plain youtube.com: iOS sends music.youtube.com to the YouTube Music App Store page when the app is missing.
    var link: String { "https://www.youtube.com/watch?v=\(id)" }
    var thumbnail: URL? { URL(string: "https://i.ytimg.com/vi/\(id)/mqdefault.jpg") }
    // "Artist - Topic" channels hold the official audio that YouTube Music plays.
    var official: Bool { channel.hasSuffix(" - Topic") }
}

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
    struct APIError: LocalizedError {
        let text: String
        var errorDescription: String? { text }
    }

    private static var cache: [String: [YouTubeMatch]] = [:]

    static func search(_ term: String) async throws -> [YouTubeMatch] {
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
            throw APIError(text: "YouTube (HTTP \(code)) \(plain(reason))")
        }
        let found = try JSONDecoder().decode(Response.self, from: data).items.compactMap { item in
            item.id.videoId.map {
                YouTubeMatch(id: $0, title: plain(item.snippet.title), channel: plain(item.snippet.channelTitle))
            }
        }
        let sorted = found.filter(\.official) + found.filter { !$0.official }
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
