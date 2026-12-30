import SwiftUI

struct CoverResult: Identifiable, Hashable {
    let id: String
    let title: String
    let thumbnail: URL?
    let full: URL?
}

// Apple's public search (no key) and the open bases MusicBrainz and Cover Art Archive.
// Each source can fail on its own; an error is shown only when nothing at all was found.
enum CoverSearch {
    private struct Release: Decodable {
        let id: String
        let title: String?
    }
    private struct Recording: Decodable { let releases: [Release]? }
    private struct Response: Decodable {
        let releases: [Release]?
        let recordings: [Recording]?
    }

    struct ServerError: LocalizedError {
        let host: String
        let code: Int
        var errorDescription: String? { "\(host) (HTTP \(code))" }
    }

    static func search(title: String, artist: String, album: String) async throws -> [CoverResult] {
        var results: [CoverResult] = []
        var failure: Error? = nil
        let knownArtist = artist == "Artista desconocido" ? "" : artist
        let knownAlbum = album == "Álbum desconocido" ? "" : album
        do {
            if !knownAlbum.isEmpty { results = try await apple("\(knownArtist) \(knownAlbum)", entity: "album") }
            if results.count < 6 { results += try await apple("\(knownArtist) \(title)", entity: "song") }
        } catch { failure = error }
        if results.count < 4 {
            do {
                if !knownAlbum.isEmpty {
                    results += try await query("release", field: "release", value: knownAlbum, artist: artist)
                    try? await Task.sleep(nanoseconds: 1_100_000_000)      // MusicBrainz pide 1 consulta por segundo
                }
                results += try await query("recording", field: "recording", value: title, artist: artist)
            } catch { failure = error }
        }
        if results.isEmpty, let failure { throw failure }
        var seen = Set<URL?>()
        return Array(results.filter { seen.insert($0.full).inserted }.prefix(18))
    }

    private static func apple(_ term: String, entity: String) async throws -> [CoverResult] {
        try await Catalog.search(term, entity: entity, limit: 12).compactMap { item in
            guard let small = item.artwork(250), let large = item.artwork(1200) else { return nil }
            return CoverResult(id: large.absoluteString, title: item.collectionName ?? item.trackName ?? "",
                               thumbnail: small, full: large)
        }
    }

    private static func query(_ entity: String, field: String, value: String, artist: String) async throws -> [CoverResult] {
        func quoted(_ text: String) -> String {
            "\"" + text.replacingOccurrences(of: "\\", with: " ").replacingOccurrences(of: "\"", with: " ") + "\""
        }
        var text = "\(field):\(quoted(value))"
        if artist != "Artista desconocido" { text += " AND artist:\(quoted(artist))" }
        var components = URLComponents(string: "https://musicbrainz.org/ws/2/\(entity)/")!
        components.queryItems = [URLQueryItem(name: "query", value: text),
                                 URLQueryItem(name: "fmt", value: "json"),
                                 URLQueryItem(name: "limit", value: "12")]
        var request = URLRequest(url: components.url!)
        request.setValue("RhythMuse/2.3 (https://github.com/bryFdz/RhythMuse)", forHTTPHeaderField: "User-Agent")
        request.timeoutInterval = 30
        var (data, response) = try await URLSession.shared.data(for: request)
        if (response as? HTTPURLResponse)?.statusCode == 503 {      // busy: one more try
            try? await Task.sleep(nanoseconds: 2_000_000_000)
            (data, response) = try await URLSession.shared.data(for: request)
        }
        let code = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard code == 200 else { throw ServerError(host: "MusicBrainz", code: code) }
        let decoded = try JSONDecoder().decode(Response.self, from: data)
        let releases = decoded.releases ?? (decoded.recordings ?? []).flatMap { $0.releases ?? [] }
        return releases.map {
            CoverResult(id: $0.id, title: $0.title ?? "",
                        thumbnail: URL(string: "https://coverartarchive.org/release/\($0.id)/front-250"),
                        full: URL(string: "https://coverartarchive.org/release/\($0.id)/front-1200"))
        }
    }
}
