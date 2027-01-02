import AVFoundation
import RhythMuseCore
import SwiftUI

// Apple's public search: no key, 30-second samples.
struct CatalogItem: Decodable, Identifiable {
    var trackId: Int? = nil
    var collectionId: Int? = nil
    var wrapperType: String? = nil
    var trackName: String? = nil
    var collectionName: String? = nil
    var artistName: String? = nil
    var artworkUrl100: String? = nil
    var previewUrl: String? = nil
    var trackViewUrl: String? = nil
    var collectionViewUrl: String? = nil

    var id: Int { trackId ?? collectionId ?? 0 }

    func artwork(_ size: Int) -> URL? {
        artworkUrl100.flatMap { URL(string: $0.replacingOccurrences(of: "100x100", with: "\(size)x\(size)")) }
    }
}

enum Catalog {
    private struct Response: Decodable { let results: [CatalogItem] }

    private static func fetch(_ path: String, _ query: [String: String]) async throws -> [CatalogItem] {
        var components = URLComponents(string: "https://itunes.apple.com/\(path)")!
        components.queryItems = query.map { URLQueryItem(name: $0.key, value: $0.value) }
        let (data, response) = try await URLSession.shared.data(from: components.url!)
        let code = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard code == 200 else { throw CoverSearch.ServerError(host: "Apple", code: code) }
        return try JSONDecoder().decode(Response.self, from: data).results
    }

    static func search(_ term: String, entity: String, limit: Int) async throws -> [CatalogItem] {
        try await fetch("search", ["term": term, "media": "music", "entity": entity, "limit": "\(limit)"])
    }

    static func songs(inAlbum id: Int) async throws -> [CatalogItem] {
        try await fetch("lookup", ["id": "\(id)", "entity": "song"]).filter { $0.wrapperType == "track" }
    }
}

// Plays one sample at a time.
@MainActor
final class SamplePlayer: ObservableObject {
    @Published private(set) var playing: Int? = nil
    private var audio: AVPlayer? = nil
    private var ended: NSObjectProtocol? = nil

    func toggle(_ item: CatalogItem, pausing player: Player) {
        let same = playing == item.id
        stop()
        guard !same, let url = item.previewUrl.flatMap({ URL(string: $0) }) else { return }
        if player.isPlaying { player.pause() }
        let next = AVPlayerItem(url: url)
        ended = NotificationCenter.default.addObserver(forName: .AVPlayerItemDidPlayToEndTime,
                                                       object: next, queue: .main) { [weak self] _ in
            Task { @MainActor in self?.stop() }
        }
        audio = AVPlayer(playerItem: next)
        audio?.play()
        playing = item.id
    }

    func stop() {
        if let ended { NotificationCenter.default.removeObserver(ended) }
        ended = nil
        audio?.pause()
        audio = nil
        playing = nil
    }
}

struct SearchView: View {
    @EnvironmentObject var player: Player
    @EnvironmentObject var ui: UIState
    @StateObject private var sample = SamplePlayer()
    @State private var text = ""
    @State private var songs: [CatalogItem] = []
    @State private var albums: [CatalogItem] = []
    @State private var opened: CatalogItem? = nil
    @State private var loading = false
    @State private var message = ""

    var body: some View {
        ScrollView(showsIndicators: false) {
            LazyVStack(spacing: 14) {
                ScreenTitle(text: tr("Explorar"))
                SearchField(prompt: tr("Encuentra tu musa"), text: $text)
                if loading { ProgressView() }
                if !message.isEmpty {
                    Text(message).font(.inter(14, .medium)).foregroundStyle(Theme.dim).padding(.top, 20)
                }
                if text.isEmpty { welcome } else { results }
            }
            .padding(.horizontal, 20)
            .padding(.top, 8)
            .padding(.bottom, 170)
        }
        .scrollDismissesKeyboard(.immediately)
        .background(Theme.background)
        .task(id: text) { await search() }
        .onChange(of: player.isPlaying) { playing in if playing { sample.stop() } }
        .onChange(of: ui.tab) { _ in sample.stop() }
        .sheet(item: $opened) { album in
            CatalogAlbumView(album: album, sample: sample)
        }
    }

    private var welcome: some View {
        VStack(spacing: 16) {
            Image(systemName: "globe").font(.system(size: 44, weight: .semibold)).foregroundStyle(.tint)
            Text(tr("Busca canciones y álbumes en internet. Las que no tienes suenan 30 segundos."))
                .font(.inter(13, .medium))
                .foregroundStyle(Theme.dim)
                .multilineTextAlignment(.center)
            NavigationLink(value: Route.charts) {
                Label(tr("Éxitos del momento"), systemImage: "chart.bar.fill")
            }
            .buttonStyle(PillStyle(filled: false))
        }
        .padding(.top, 40)
    }

    @ViewBuilder private var results: some View {
        if !albums.isEmpty {
            SectionTitle(title: tr("Álbumes"))
            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(alignment: .top, spacing: 14) {
                    ForEach(albums) { album in
                        Button { opened = album } label: {
                            VStack(alignment: .leading, spacing: 4) {
                                RemoteCover(url: album.artwork(300), size: 132)
                                Text(album.collectionName ?? "").font(.inter(13, .bold)).lineLimit(1)
                                Text(album.artistName ?? "").font(.inter(12, .medium))
                                    .foregroundStyle(Theme.dim).lineLimit(1)
                            }
                            .foregroundStyle(.white)
                            .frame(width: 132, alignment: .leading)
                        }
                        .buttonStyle(PressStyle())
                    }
                }
            }
        }
        if !songs.isEmpty {
            SectionTitle(title: tr("Canciones"))
            ForEach(songs) { CatalogRow(item: $0, sample: sample) }
        }
    }

    // Runs again on every keystroke, which cancels the previous one.
    private func search() async {
        let term = text.trimmingCharacters(in: .whitespaces)
        message = ""
        guard term.count >= 2 else {
            songs = []
            albums = []
            loading = false
            return
        }
        try? await Task.sleep(nanoseconds: 500_000_000)
        guard !Task.isCancelled else { return }
        loading = true
        do {
            let foundSongs = try await Catalog.search(term, entity: "song", limit: 30)
            let foundAlbums = try await Catalog.search(term, entity: "album", limit: 10)
            guard !Task.isCancelled else { return }
            songs = foundSongs
            albums = foundAlbums
            if songs.isEmpty && albums.isEmpty { message = tr("Sin resultados") }
        } catch {
            guard !Task.isCancelled else { return }
            songs = []
            albums = []
            message = tr("No se pudo conectar") + ": " + error.localizedDescription
        }
        loading = false
    }
}

private struct RemoteCover: View {
    let url: URL?
    let size: CGFloat

    var body: some View {
        AsyncImage(url: url) { $0.resizable().scaledToFill() } placeholder: { Theme.card }
            .frame(width: size, height: size)
            .clipShape(RoundedRectangle(cornerRadius: size * 0.14, style: .continuous))
    }
}

private struct CatalogRow: View {
    @EnvironmentObject var library: Library
    @EnvironmentObject var player: Player
    let item: CatalogItem
    @ObservedObject var sample: SamplePlayer
    @State private var sending: SongRef? = nil

    // The same song in the library, if there is one.
    private var owned: Track? {
        guard let name = item.trackName, let artist = item.artistName else { return nil }
        return library.tracks.first {
            $0.title.localizedCaseInsensitiveCompare(name) == .orderedSame
                && (artist.localizedStandardContains($0.artist) || $0.artist.localizedStandardContains(artist))
        }
    }

    var body: some View {
        let mine = owned
        Button {
            if let mine {
                sample.stop()
                player.play([mine])
            } else {
                sample.toggle(item, pausing: player)
            }
        } label: {
            HStack(spacing: 12) {
                RemoteCover(url: item.artwork(100), size: 50)
                VStack(alignment: .leading, spacing: 3) {
                    Text(item.trackName ?? "").font(.inter(15, .semibold)).lineLimit(1)
                    Text(item.artistName ?? "").font(.inter(12, .medium)).foregroundStyle(Theme.dim).lineLimit(1)
                }
                Spacer(minLength: 0)
                Image(systemName: mine != nil ? "play.circle.fill" : sample.playing == item.id ? "stop.circle" : "play.circle")
                    .font(.system(size: 26))
                    .foregroundStyle(mine != nil ? AnyShapeStyle(.tint) : AnyShapeStyle(.white))
            }
            .foregroundStyle(.white)
            .contentShape(Rectangle())
        }
        .buttonStyle(PressStyle())
        .sheet(item: $sending) { SendView(song: $0) }
        .contextMenu {
            Button { sending = SongRef(title: item.trackName ?? "", artist: item.artistName ?? "") } label: {
                Label(tr("Enviar a…"), systemImage: "paperplane")
            }
            if let address = URL(string: item.trackViewUrl ?? "") {
                Link(destination: address) { Label(tr("Abrir en Apple Music"), systemImage: "arrow.up.right.square") }
            }
            Button { UIPasteboard.general.string = "\(item.artistName ?? "") - \(item.trackName ?? "")" } label: {
                Label(tr("Copiar nombre"), systemImage: "doc.on.doc")
            }
        }
    }
}

private struct CatalogAlbumView: View {
    @Environment(\.dismiss) private var dismiss
    let album: CatalogItem
    let sample: SamplePlayer
    @State private var songs: [CatalogItem] = []
    @State private var loading = true
    @State private var message = ""

    var body: some View {
        ScrollView(showsIndicators: false) {
            VStack(spacing: 14) {
                RemoteCover(url: album.artwork(600), size: 200)
                Text(album.collectionName ?? "").font(.inter(20, .bold)).multilineTextAlignment(.center)
                Text(album.artistName ?? "").font(.inter(14, .medium)).foregroundStyle(Theme.dim)
                Button(tr("Cerrar")) { dismiss() }.buttonStyle(PillStyle(filled: false))
                if loading { ProgressView() }
                if !message.isEmpty { Text(message).font(.inter(13)).foregroundStyle(Theme.dim) }
                ForEach(songs) { CatalogRow(item: $0, sample: sample) }
            }
            .padding(20)
        }
        .background(Theme.background)
        .foregroundStyle(.white)
        .overlay(alignment: .top) { ToastView() }
        .task {
            do { songs = try await Catalog.songs(inAlbum: album.collectionId ?? 0) }
            catch { message = tr("No se pudo conectar") + ": " + error.localizedDescription }
            loading = false
        }
        .onDisappear { sample.stop() }
    }
}
