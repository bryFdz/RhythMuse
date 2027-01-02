import RhythMuseCore
import SwiftUI

enum TrackSort: String, CaseIterable {
    case original = "Orden original"
    case added = "Fecha añadida"
    case title = "Título"
    case artist = "Artista"
    case duration = "Duración"
}

struct CollectionView: View {
    @EnvironmentObject var library: Library
    @EnvironmentObject var player: Player
    @EnvironmentObject var ui: UIState
    @Environment(\.dismiss) var dismiss
    let route: Route
    @State var sort = TrackSort.original
    @State var searching = false
    @State var text = ""
    @State var renaming = false
    @State var newName = ""

    private var playlistID: UUID? {
        if case .playlist(let id) = route { return id }
        return nil
    }

    private var title: String {
        switch route {
        case .allSongs: return tr("Canciones")
        case .liked: return tr("Favoritos")
        case .history: return tr("Historial")
        case .topPlayed: return tr("Más escuchadas")
        case .recentlyAdded: return tr("Añadidas hace poco")
        case .playlist(let id): return library.playlist(id)?.name ?? tr("Lista")
        case .album(let name), .artist(let name), .genre(let name): return shownName(name)
        default: return ""
        }
    }

    private var source: [Track] {
        switch route {
        case .allSongs: return library.tracks
        case .liked: return library.favorites.sorted { $0.added > $1.added }
        case .history: return library.history
        case .topPlayed: return library.mostPlayed
        case .recentlyAdded: return library.recentlyAdded
        case .playlist(let id): return library.tracks(library.playlist(id)?.trackIDs ?? [])
        case .album(let name): return library.tracks.filter { $0.album == name }.sorted { $0.id < $1.id }
        case .artist(let name): return library.tracks.filter { $0.artist == name }
        case .genre(let name): return library.tracks.filter { ($0.genre ?? "Sin género") == name }
        default: return []
        }
    }

    private var shown: [Track] {
        var list = source
        if !text.isEmpty {
            list = list.filter { $0.title.localizedStandardContains(text) || $0.artist.localizedStandardContains(text) }
        }
        switch sort {
        case .original: break
        case .added: list.sort { $0.added > $1.added }
        case .title: list.sort { $0.title.localizedCaseInsensitiveCompare($1.title) == .orderedAscending }
        case .artist: list.sort { $0.artist.localizedCaseInsensitiveCompare($1.artist) == .orderedAscending }
        case .duration: list.sort { $0.duration < $1.duration }
        }
        return list
    }

    var body: some View {
        let tracks = shown
        let first = source.first
        let palette = first.map { library.palette(for: $0.id) } ?? Palette.placeholder(title)
        return ScrollView(showsIndicators: false) {
            LazyVStack(spacing: 14) {
                header(tracks, first: first)
                if searching { SearchField(prompt: trf("Buscar en %@", title), text: $text) }
                ForEach(Array(tracks.enumerated()), id: \.element.id) { i, track in
                    TrackRow(track: track, playlistID: playlistID, scope: tracks.map(\.id)) { player.play(tracks, startAt: i) }
                }
            }
            .padding(.horizontal, 20)
            .padding(.bottom, 170)
        }
        .background(alignment: .top) {
            LinearGradient(colors: [palette.main, palette.dark, .black], startPoint: .top, endPoint: .bottom)
                .frame(height: 520)
                .ignoresSafeArea()
        }
        .background(Theme.background)
        .alert(tr("Cambiar nombre"), isPresented: $renaming) {
            TextField(tr("Nombre"), text: $newName)
            Button(tr("Guardar")) { if let playlistID { library.renamePlaylist(playlistID, to: newName) } }
            Button(tr("Cancelar"), role: .cancel) {}
        }
    }

    private func header(_ tracks: [Track], first: Track?) -> some View {
        VStack(spacing: 14) {
            HStack {
                BackButton()
                Spacer()
                if playlistID != nil { playlistMenu }
            }
            cover(first)
            VStack(alignment: .leading, spacing: 10) {
                Text(title).font(.inter(30, .bold)).lineLimit(2)
                Text(summaryText(source)).font(.inter(13, .medium)).foregroundStyle(Theme.dim)
                HStack(spacing: 10) {
                    Button { player.play(tracks, shuffle: false) } label: { Label(tr("Reproducir"), systemImage: "play.fill") }
                        .buttonStyle(PillStyle())
                    Button { player.playShuffled(tracks) } label: { CircleIcon(name: "shuffle") }
                        .buttonStyle(PressStyle())
                    Button { searching.toggle(); text = "" } label: { CircleIcon(name: "magnifyingglass") }
                        .buttonStyle(PressStyle())
                    if !tracks.isEmpty {
                        Button { ui.selection = TrackSelection(ids: [], scope: tracks.map(\.id), playlistID: playlistID) } label: {
                            CircleIcon(name: "checkmark.circle")
                        }
                        .buttonStyle(PressStyle())
                        .accessibilityLabel(tr("Seleccionar"))
                    }
                }
                Menu {
                    Picker(tr("Ordenar"), selection: $sort) {
                        ForEach(TrackSort.allCases, id: \.self) { Text(tr($0.rawValue)).tag($0) }
                    }
                } label: {
                    HStack(spacing: 4) {
                        Text(tr(sort.rawValue).lowercased())
                        Image(systemName: "chevron.down")
                    }
                    .font(.inter(13, .semibold))
                    .foregroundStyle(Theme.dim)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private var isArtist: Bool {
        if case .artist = route { return true }
        return false
    }

    @ViewBuilder private func cover(_ first: Track?) -> some View {
        if route == .liked {
            Image(systemName: "heart").font(.system(size: 100, weight: .regular)).frame(height: 200)
        } else if isArtist, let first {
            CoverImage(id: first.id, iconSize: 60).frame(width: 190, height: 190).clipShape(Circle())
        } else if let first {
            ArtworkView(id: first.id, size: 220).shadow(color: .black.opacity(0.5), radius: 20, y: 10)
        } else {
            Image(systemName: "music.note.list").font(.system(size: 80)).frame(height: 200)
        }
    }

    private var playlistMenu: some View {
        Menu {
            Button { newName = title; renaming = true } label: { Label(tr("Cambiar nombre"), systemImage: "pencil") }
            Button(role: .destructive) {
                if let playlistID {
                    dismiss()
                    library.deletePlaylist(playlistID)
                }
            } label: { Label(tr("Borrar lista"), systemImage: "trash") }
        } label: {
            CircleIcon(name: "ellipsis")
        }
    }
}
