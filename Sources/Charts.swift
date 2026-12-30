import AVFoundation
import SwiftUI

// Most played songs and albums from Apple's public feeds (no key needed).
// Apple publishes lists per country only, so the worldwide one is computed from several of them.
struct ChartSong: Identifiable, Codable {
    let id: String
    let name: String
    let artistName: String
    var artworkUrl100: String? = nil
    var url: String? = nil

    // The same release can have different ids in different stores.
    var key: String { (name + "|" + artistName).lowercased() }
}

enum ChartKind: String, CaseIterable {
    case songs, albums

    var title: String { self == .songs ? tr("Canciones") : tr("Álbumes") }
}

// Last list seen, with the order it had before it changed, so movements survive restarts.
private struct ChartSnapshot: Codable {
    var date: Date
    var items: [ChartSong]
    var previous: [String]
}

private struct ChartFeed: Decodable {
    struct Feed: Decodable { let results: [ChartSong] }
    let feed: Feed
}

private struct Lookup: Decodable {
    struct Result: Decodable { var previewUrl: String? = nil }
    let results: [Result]
}

enum ChartService {
    static let worldwide = "world"
    static let countries = ["us", "mx", "es", "ar", "co", "br", "gb", "fr", "de", "it", "jp", "kr"]

    static func fetch(_ country: String, _ kind: ChartKind) async throws -> [ChartSong] {
        guard let address = URL(string:
            "https://rss.marketingtools.apple.com/api/v2/\(country)/music/most-played/50/\(kind.rawValue).json")
        else { return [] }
        let (bytes, _) = try await URLSession.shared.data(from: address)
        return try JSONDecoder().decode(ChartFeed.self, from: bytes).feed.results
    }

    // Each country gives 50 points to its first place, 49 to the second, and so on.
    static func combined(_ kind: ChartKind) async throws -> [ChartSong] {
        let lists = await withTaskGroup(of: [ChartSong].self) { group in
            for country in countries {
                group.addTask { (try? await fetch(country, kind)) ?? [] }
            }
            var all: [[ChartSong]] = []
            for await list in group { if !list.isEmpty { all.append(list) } }
            return all
        }
        // With only a few stores answering it would not be a worldwide list.
        guard lists.count >= 4 else { throw URLError(.cannotLoadFromNetwork) }
        var score: [String: Int] = [:]
        var item: [String: ChartSong] = [:]
        for list in lists {
            for (i, song) in list.enumerated() {
                score[song.key, default: 0] += 50 - min(i, 49)
                if item[song.key] == nil { item[song.key] = song }
            }
        }
        let order = score.keys.sorted { (score[$0]!, $1) > (score[$1]!, $0) }
        return order.prefix(50).compactMap { item[$0] }
    }
}

struct ChartsView: View {
    @EnvironmentObject var library: Library
    @EnvironmentObject var player: Player
    @AppStorage("chartCountry") private var country = ChartService.worldwide
    @AppStorage("chartKind") private var kindName = ChartKind.songs.rawValue
    @State private var songs: [ChartSong] = []
    @State private var previous: [String] = []
    @State private var loading = false
    @State private var message = ""
    @State private var preview: AVPlayer? = nil
    @State private var previewing = ""

    private var kind: ChartKind { ChartKind(rawValue: kindName) ?? .songs }

    var body: some View {
        SubScreen(title: tr("Éxitos")) {
            Picker("", selection: $kindName) {
                ForEach(ChartKind.allCases, id: \.rawValue) { Text($0.title).tag($0.rawValue) }
            }
            .pickerStyle(.segmented)
            Menu {
                Picker(tr("País"), selection: $country) {
                    Text(countryName(ChartService.worldwide)).tag(ChartService.worldwide)
                    ForEach(ChartService.countries, id: \.self) { Text(countryName($0)).tag($0) }
                }
            } label: {
                Label(countryName(country), systemImage: "globe").font(.inter(14, .semibold))
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            if loading { ProgressView() }
            if !message.isEmpty { Text(message).font(.inter(13)).foregroundStyle(Theme.dim) }
            if songs.count >= 3 { podium }
            LazyVStack(spacing: 14) {
                ForEach(Array(songs.enumerated().dropFirst(songs.count >= 3 ? 3 : 0)), id: \.element.id) { i, song in
                    row(i + 1, song)
                }
            }
            Text(country == ChartService.worldwide
                 ? tr("Lista mundial calculada con las listas de Apple Music de 12 países.")
                 : tr("Lista de Apple Music. Las que no tienes suenan 30 segundos."))
                .font(.inter(11))
                .foregroundStyle(Theme.dim)
        }
        .task(id: country + kindName) { await load() }
        .refreshable { await load() }
        .onDisappear { stopPreview() }
        .onChange(of: player.isPlaying) { playing in if playing { stopPreview() } }
    }

    private func countryName(_ code: String) -> String {
        if code == ChartService.worldwide { return tr("Mundial") }
        return Locale(identifier: Language.current).localizedString(forRegionCode: code.uppercased()) ?? code.uppercased()
    }

    private func owned(_ song: ChartSong) -> Track? {
        guard kind == .songs else { return nil }
        return library.tracks.first {
            $0.title.localizedCaseInsensitiveCompare(song.name) == .orderedSame
                && (song.artistName.localizedStandardContains($0.artist) || $0.artist.localizedStandardContains(song.artistName))
        }
    }

    // MARK: Rows

    private var podium: some View {
        VStack(spacing: 12) {
            tile(1, songs[0], height: 230)
            HStack(spacing: 12) {
                tile(2, songs[1], height: 160)
                tile(3, songs[2], height: 160)
            }
        }
    }

    private func artwork(_ song: ChartSong, size: Int) -> some View {
        let address = song.artworkUrl100?.replacingOccurrences(of: "100x100", with: "\(size)x\(size)")
        return AsyncImage(url: URL(string: address ?? "")) { image in image.resizable().scaledToFill() }
            placeholder: { Theme.card }
    }

    private func tile(_ rank: Int, _ song: ChartSong, height: CGFloat) -> some View {
        Color.clear
            .frame(height: height)
            .overlay(artwork(song, size: 600))
            .overlay(LinearGradient(colors: [.clear, .black.opacity(0.9)], startPoint: .center, endPoint: .bottom))
            .overlay(alignment: .bottomLeading) {
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                        Text("#\(rank)").font(.inter(20, .heavy))
                        movement(rank, song)
                    }
                    Text(song.name).font(.inter(rank == 1 ? 18 : 13, .bold)).lineLimit(1)
                    Text(song.artistName).font(.inter(rank == 1 ? 13 : 11, .medium)).lineLimit(1).opacity(0.8)
                }
                .padding(12)
            }
            .overlay(alignment: .topTrailing) { playIcon(song).padding(10).shadow(radius: 6) }
            .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
            .modifier(ChartActions(song: song, sendable: kind == .songs, tap: { play(song) }))
    }

    private func row(_ rank: Int, _ song: ChartSong) -> some View {
        HStack(spacing: 12) {
            VStack(spacing: 2) {
                Text("\(rank)").font(.inter(15, .bold)).foregroundStyle(Theme.dim)
                movement(rank, song)
            }
            .frame(width: 34)
            artwork(song, size: 100)
                .frame(width: 50, height: 50)
                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
            VStack(alignment: .leading, spacing: 3) {
                Text(song.name).font(.inter(15, .semibold)).lineLimit(1)
                Text(song.artistName).font(.inter(12, .medium)).foregroundStyle(Theme.dim).lineLimit(1)
            }
            Spacer(minLength: 0)
            playIcon(song)
        }
        .modifier(ChartActions(song: song, sendable: kind == .songs, tap: { play(song) }))
    }

    private func playIcon(_ song: ChartSong) -> some View {
        let mine = owned(song) != nil
        return Image(systemName: mine ? "play.circle.fill" : previewing == song.id ? "stop.circle" : "play.circle")
            .font(.system(size: 26))
            .foregroundStyle(mine ? AnyShapeStyle(.tint) : AnyShapeStyle(.white))
    }

    // Change since the list was last different. Nothing is shown the first time.
    @ViewBuilder private func movement(_ rank: Int, _ song: ChartSong) -> some View {
        if !previous.isEmpty {
            if let old = previous.firstIndex(of: song.key) {
                let change = old + 1 - rank
                if change != 0 {
                    Text(change > 0 ? "▲\(change)" : "▼\(-change)")
                        .font(.inter(10, .bold))
                        .foregroundStyle(change > 0 ? Color.green : Color.red)
                }
            } else {
                Text(tr("NUEVA")).font(.inter(9, .heavy)).foregroundStyle(.tint)
            }
        }
    }

    // MARK: Data

    private var cacheFile: URL {
        FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("chart-\(country)-\(kindName).json")
    }

    private func load() async {
        message = ""
        stopPreview()
        let file = cacheFile
        let wantedCountry = country
        let wantedKind = kind
        // Show the saved list right away, then refresh it.
        let saved = (try? Data(contentsOf: file)).flatMap { try? JSONDecoder().decode(ChartSnapshot.self, from: $0) }
        songs = saved?.items ?? []
        previous = saved?.previous ?? []
        loading = true
        defer { loading = false }
        do {
            let fresh = wantedCountry == ChartService.worldwide
                ? try await ChartService.combined(wantedKind)
                : try await ChartService.fetch(wantedCountry, wantedKind)
            guard !Task.isCancelled, !fresh.isEmpty else { return }
            var before = saved?.previous ?? []
            if let saved, saved.items.map(\.key) != fresh.map(\.key) { before = saved.items.map(\.key) }
            songs = fresh
            previous = before
            try? JSONEncoder().encode(ChartSnapshot(date: Date(), items: fresh, previous: before))
                .write(to: file, options: .atomic)
        } catch {
            guard !Task.isCancelled else { return }
            if let saved {
                message = trf("Sin conexión. Lista guardada el %@",
                              saved.date.formatted(date: .abbreviated, time: .shortened))
            } else {
                message = tr("No se pudo cargar la lista. Revisa la conexión o la VPN.")
            }
        }
    }

    // MARK: Playback

    private func play(_ song: ChartSong) {
        if let mine = owned(song) {
            stopPreview()
            player.play([mine])
        } else {
            toggle(song)
        }
    }

    private func stopPreview() {
        preview?.pause()
        preview = nil
        previewing = ""
    }

    private func toggle(_ song: ChartSong) {
        let same = previewing == song.id
        stopPreview()
        message = ""
        let store = country == ChartService.worldwide ? "us" : country
        // For an album, the sample is that of its first song.
        let entity = kind == .albums ? "&entity=song" : ""
        guard !same, let address = URL(string: "https://itunes.apple.com/lookup?id=\(song.id)&country=\(store)\(entity)")
        else { return }
        previewing = song.id
        Task { @MainActor in
            let found = try? await URLSession.shared.data(from: address)
            let link = found.flatMap { try? JSONDecoder().decode(Lookup.self, from: $0.0) }?
                .results.compactMap(\.previewUrl).first
            guard previewing == song.id else { return }
            guard let link, let audio = URL(string: link) else {
                previewing = ""
                message = tr("Esta canción no tiene muestra")
                return
            }
            if player.isPlaying { player.pause() }
            preview = AVPlayer(url: audio)
            preview?.play()
        }
    }
}

private struct ChartActions: ViewModifier {
    let song: ChartSong
    let sendable: Bool
    let tap: () -> Void
    @State private var sending: SongRef? = nil

    func body(content: Content) -> some View {
        content
            .contentShape(Rectangle())
            .onTapGesture(perform: tap)
            .sheet(item: $sending) { SendView(song: $0) }
            .contextMenu {
                if sendable {
                    Button { sending = SongRef(title: song.name, artist: song.artistName) } label: {
                        Label(tr("Enviar a…"), systemImage: "paperplane")
                    }
                }
                if let address = URL(string: song.url ?? "") {
                    Link(destination: address) { Label(tr("Abrir en Apple Music"), systemImage: "arrow.up.right.square") }
                }
                Button { UIPasteboard.general.string = "\(song.artistName) - \(song.name)" } label: {
                    Label(tr("Copiar nombre"), systemImage: "doc.on.doc")
                }
            }
    }
}
