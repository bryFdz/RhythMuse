import AVFoundation
import SwiftUI

// Most played songs per country, from Apple's public feed (no key needed).
// Apple publishes no worldwide list, so the country is chosen.
struct ChartSong: Identifiable, Decodable {
    let id: String
    let name: String
    let artistName: String
    var artworkUrl100: String? = nil
    var url: String? = nil
}

private struct ChartFeed: Decodable {
    struct Feed: Decodable { let results: [ChartSong] }
    let feed: Feed
}

private struct Lookup: Decodable {
    struct Result: Decodable { var previewUrl: String? = nil }
    let results: [Result]
}

struct ChartsView: View {
    @EnvironmentObject var library: Library
    @EnvironmentObject var player: Player
    @AppStorage("chartCountry") private var country = "us"
    @State private var songs: [ChartSong] = []
    @State private var loading = false
    @State private var message = ""
    @State private var preview: AVPlayer? = nil
    @State private var previewing = ""

    static let countries = ["us", "mx", "es", "ar", "co", "br", "gb", "fr", "de", "it", "jp", "kr"]

    var body: some View {
        SubScreen(title: tr("Éxitos")) {
            Menu {
                Picker(tr("País"), selection: $country) {
                    ForEach(Self.countries, id: \.self) { Text(countryName($0)).tag($0) }
                }
            } label: {
                Label(countryName(country), systemImage: "globe").font(.inter(14, .semibold))
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            if loading { ProgressView() }
            if !message.isEmpty { Text(message).font(.inter(13)).foregroundStyle(Theme.dim) }
            LazyVStack(spacing: 14) {
                ForEach(Array(songs.enumerated()), id: \.element.id) { i, song in row(i + 1, song) }
            }
            Text(tr("Lista de Apple Music. Las que no tienes suenan 30 segundos."))
                .font(.inter(11))
                .foregroundStyle(Theme.dim)
        }
        .task(id: country) { await load() }
        .onDisappear { stopPreview() }
        .onChange(of: player.isPlaying) { playing in if playing { stopPreview() } }
    }

    private func countryName(_ code: String) -> String {
        Locale(identifier: Language.current).localizedString(forRegionCode: code.uppercased()) ?? code.uppercased()
    }

    private func owned(_ song: ChartSong) -> Track? {
        library.tracks.first {
            $0.title.localizedCaseInsensitiveCompare(song.name) == .orderedSame
                && (song.artistName.localizedStandardContains($0.artist) || $0.artist.localizedStandardContains(song.artistName))
        }
    }

    private func row(_ rank: Int, _ song: ChartSong) -> some View {
        let mine = owned(song)
        return HStack(spacing: 12) {
            Text("\(rank)").font(.inter(15, .bold)).foregroundStyle(Theme.dim).frame(width: 28)
            AsyncImage(url: URL(string: song.artworkUrl100 ?? "")) { image in image.resizable() } placeholder: { Theme.card }
                .frame(width: 50, height: 50)
                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
            VStack(alignment: .leading, spacing: 3) {
                Text(song.name).font(.inter(15, .semibold)).lineLimit(1)
                Text(song.artistName).font(.inter(12, .medium)).foregroundStyle(Theme.dim).lineLimit(1)
            }
            Spacer(minLength: 0)
            Image(systemName: mine != nil ? "play.circle.fill" : previewing == song.id ? "stop.circle" : "play.circle")
                .font(.system(size: 26))
                .foregroundStyle(mine != nil ? AnyShapeStyle(.tint) : AnyShapeStyle(.white))
        }
        .contentShape(Rectangle())
        .onTapGesture {
            if let mine {
                stopPreview()
                player.play([mine])
            } else {
                toggle(song)
            }
        }
        .contextMenu {
            if let address = URL(string: song.url ?? "") {
                Link(destination: address) { Label(tr("Abrir en Apple Music"), systemImage: "arrow.up.right.square") }
            }
            Button { UIPasteboard.general.string = "\(song.artistName) - \(song.name)" } label: {
                Label(tr("Copiar nombre"), systemImage: "doc.on.doc")
            }
        }
    }

    private func load() async {
        loading = true
        message = ""
        songs = []
        stopPreview()
        defer { loading = false }
        guard let address = URL(string: "https://rss.marketingtools.apple.com/api/v2/\(country)/music/most-played/50/songs.json")
        else { return }
        do {
            let (bytes, _) = try await URLSession.shared.data(from: address)
            songs = try JSONDecoder().decode(ChartFeed.self, from: bytes).feed.results
        } catch {
            if !Task.isCancelled { message = tr("No se pudo cargar la lista. Revisa la conexión o la VPN.") }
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
        guard !same, let address = URL(string: "https://itunes.apple.com/lookup?id=\(song.id)&country=\(country)") else { return }
        previewing = song.id
        Task { @MainActor in
            let found = try? await URLSession.shared.data(from: address)
            let link = found.flatMap { try? JSONDecoder().decode(Lookup.self, from: $0.0) }?.results.first?.previewUrl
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
