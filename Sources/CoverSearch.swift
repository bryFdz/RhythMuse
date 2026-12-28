import SwiftUI

struct CoverResult: Identifiable, Hashable {
    let id: String          // identificador de la edición en MusicBrainz
    let title: String

    var thumbnail: URL? { URL(string: "https://coverartarchive.org/release/\(id)/front-250") }
    var full: URL? { URL(string: "https://coverartarchive.org/release/\(id)/front-1200") }
}

// Bases abiertas: MusicBrainz para buscar y Cover Art Archive para las imágenes.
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

    static func search(title: String, artist: String, album: String) async throws -> [CoverResult] {
        var results: [CoverResult] = []
        if !album.isEmpty && album != "Álbum desconocido" {
            results = try await query("release", field: "release", value: album, artist: artist)
        }
        if results.count < 4 {
            try? await Task.sleep(nanoseconds: 1_100_000_000)      // MusicBrainz pide 1 consulta por segundo
            results += try await query("recording", field: "recording", value: title, artist: artist)
        }
        var seen = Set<String>()
        return Array(results.filter { seen.insert($0.id).inserted }.prefix(18))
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
        request.setValue("RhythMuse/2.1 (https://github.com/bryFdz/RhythMuse)", forHTTPHeaderField: "User-Agent")
        request.timeoutInterval = 30
        let (data, response) = try await URLSession.shared.data(for: request)
        guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw URLError(.badServerResponse) }
        let decoded = try JSONDecoder().decode(Response.self, from: data)
        let releases = decoded.releases ?? (decoded.recordings ?? []).flatMap { $0.releases ?? [] }
        return releases.map { CoverResult(id: $0.id, title: $0.title ?? "") }
    }
}
