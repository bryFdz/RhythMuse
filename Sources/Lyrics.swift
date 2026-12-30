import AVFoundation
import SwiftUI
import UniformTypeIdentifiers

struct LyricWord {
    let time: Double
    let text: String
}

struct LyricLine: Identifiable {
    let id: Int
    let time: Double?
    let text: String
    let words: [LyricWord]
}

private struct ParsedLine {
    let time: Double
    let text: String
    let words: [LyricWord]
}

enum Lyrics {
    // Primero un .lrc junto a la canción; si no hay, la letra incrustada.
    static func load(audio: URL, lrc: URL) async -> [LyricLine] {
        if let text = (try? String(contentsOf: lrc, encoding: .utf8))
            ?? (try? String(contentsOf: lrc, encoding: .isoLatin1)) {
            return parse(text)
        }
        if let embedded = try? await AVURLAsset(url: audio).load(.lyrics), !embedded.isEmpty {
            return parse(embedded)
        }
        return []
    }

    private static func seconds(_ tag: Substring) -> Double? {
        let parts = tag.split(separator: ":")
        guard parts.count == 2, let m = Double(parts[0]), let s = Double(parts[1]) else { return nil }
        return m * 60 + s
    }

    // Marcas por palabra del formato LRC ampliado: <00:12.34>palabra
    private static func words(in line: String) -> (String, [LyricWord]) {
        guard line.contains("<") else { return (line, []) }
        var text = ""
        var result: [LyricWord] = []
        for (i, piece) in line.components(separatedBy: "<").enumerated() {
            if i > 0, let close = piece.firstIndex(of: ">"), let time = seconds(piece[..<close]) {
                let word = String(piece[piece.index(after: close)...])
                if !word.isEmpty { result.append(LyricWord(time: time, text: word)) }
                text += word
            } else {
                text += (i > 0 ? "<" : "") + piece
            }
        }
        return (text.trimmingCharacters(in: .whitespaces), result)
    }

    static func parse(_ source: String) -> [LyricLine] {
        var timed: [ParsedLine] = []
        var plain: [String] = []
        for raw in source.components(separatedBy: .newlines) {
            var rest = Substring(raw)
            var stamps: [Double] = []
            var isTag = false
            while rest.hasPrefix("["), let close = rest.firstIndex(of: "]") {
                let tag = rest[rest.index(after: rest.startIndex)..<close]
                if let time = seconds(tag) { stamps.append(time) } else { isTag = true }
                rest = rest[rest.index(after: close)...]
            }
            let (text, lineWords) = words(in: rest.trimmingCharacters(in: .whitespaces))
            if !stamps.isEmpty {
                for time in stamps {
                    timed.append(ParsedLine(time: time, text: text, words: lineWords))
                }
            } else if !isTag {
                plain.append(text)
            }
        }
        if !timed.isEmpty {
            return timed.sorted { $0.time < $1.time }.enumerated().map {
                LyricLine(id: $0.offset, time: $0.element.time, text: $0.element.text, words: $0.element.words)
            }
        }
        if plain.allSatisfy({ $0.isEmpty }) { return [] }
        return plain.enumerated().map { LyricLine(id: $0.offset, time: nil, text: $0.element, words: []) }
    }

    static func activeLine(_ lines: [LyricLine], at time: Double) -> Int? {
        lines.last { ($0.time ?? .infinity) <= time + 0.2 }?.id
    }
}

// Base de letras libre lrclib.net. Solo se consulta cuando se toca el botón.
enum LRCLib {
    private struct Item: Decodable {
        let syncedLyrics: String?
        let plainLyrics: String?
        let duration: Double?
    }

    static func fetch(title: String, artist: String, duration: Double) async throws -> String? {
        var components = URLComponents(string: "https://lrclib.net/api/search")!
        var query = [URLQueryItem(name: "track_name", value: title)]
        if artist != "Artista desconocido" { query.append(URLQueryItem(name: "artist_name", value: artist)) }
        components.queryItems = query
        var request = URLRequest(url: components.url!)
        request.setValue("RhythMuse/2.1", forHTTPHeaderField: "User-Agent")
        request.timeoutInterval = 30
        let (data, response) = try await URLSession.shared.data(for: request)
        guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw URLError(.badServerResponse) }
        let items = try JSONDecoder().decode([Item].self, from: data)
        let close = items.filter { abs(($0.duration ?? 0) - duration) <= 4 }
        if let synced = close.compactMap(\.syncedLyrics).first(where: { !$0.isEmpty }) { return synced }
        return close.compactMap(\.plainLyrics).first { !$0.isEmpty }
    }
}

struct LyricsView: View {
    @EnvironmentObject var library: Library
    @EnvironmentObject var player: Player
    @EnvironmentObject var clock: PlaybackClock
    @AppStorage("lyricSize") var size = 28.0
    let lines: [LyricLine]
    @State var searching = false
    @State var message = ""
    @State var picking = false

    var body: some View {
        if lines.isEmpty { empty } else { scroller }
    }

    private var empty: some View {
        VStack(spacing: 14) {
            Text(tr("Sin letra")).font(.inter(24, .bold))
            if searching { ProgressView() }
            if !message.isEmpty {
                Text(message).font(.inter(14)).foregroundStyle(Theme.dim).multilineTextAlignment(.center)
            }
            Button { search() } label: { Text(tr("Buscar en LRCLIB (usa internet)")) }
                .buttonStyle(PillStyle())
                .disabled(searching)
            Button { picking = true } label: { Text(tr("Elegir archivo .lrc")) }
                .buttonStyle(PillStyle(filled: false))
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .fileImporter(isPresented: $picking,
                      allowedContentTypes: [UTType(filenameExtension: "lrc") ?? .plainText, .plainText]) { result in
            if case .success(let url) = result, let track = player.current {
                message = library.setLyrics(from: url, for: track)
                    ? "" : tr("No se pudo guardar el archivo de letra.")
            }
        }
    }

    private func search() {
        guard let track = player.current else { return }
        searching = true
        message = ""
        Task {
            do {
                if let text = try await LRCLib.fetch(title: track.title, artist: track.artist, duration: track.duration) {
                    if !library.saveLyrics(text, for: track) {
                        message = tr("Se encontró la letra, pero no se pudo guardar.")
                    }
                } else {
                    message = tr("No se encontró. Revisa el título y el artista del archivo.")
                }
            } catch {
                message = tr("No se pudo conectar") + ": " + error.localizedDescription
            }
            searching = false
        }
    }

    private var scroller: some View {
        let active = Lyrics.activeLine(lines, at: clock.time)
        return ScrollViewReader { proxy in
            ScrollView(showsIndicators: false) {
                LazyVStack(alignment: .leading, spacing: 22) {
                    ForEach(lines) { line in
                        row(line, active: active)
                            .id(line.id)
                            .onTapGesture { if let t = line.time { player.seek(t) } }
                    }
                }
                .padding(.vertical, 80)
            }
            .onAppear { if let active { proxy.scrollTo(active, anchor: .center) } }
            .onChange(of: active) { id in
                if let id { withAnimation(.easeInOut(duration: 0.4)) { proxy.scrollTo(id, anchor: .center) } }
            }
        }
    }

    private func row(_ line: LyricLine, active: Int?) -> some View {
        let isActive = line.id == active
        let synced = line.time != nil
        return content(line, active: isActive)
            .font(.inter(CGFloat(size), .bold))
            .frame(maxWidth: .infinity, alignment: .leading)
            .opacity(!synced || isActive ? 1 : 0.32)
            .blur(radius: !synced || isActive ? 0 : 1.2)
            .contentShape(Rectangle())
    }

    private func content(_ line: LyricLine, active: Bool) -> Text {
        if active && !line.words.isEmpty {
            var result = Text("")
            for word in line.words {
                let color: Color = word.time <= clock.time ? .white : .white.opacity(0.35)
                result = result + Text(word.text).foregroundColor(color)
            }
            return result
        }
        return Text(line.text.isEmpty ? "• • •" : line.text)
    }
}
