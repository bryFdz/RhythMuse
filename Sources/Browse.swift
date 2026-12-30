import SwiftUI

struct ScreenTitle: View {
    let text: String

    var body: some View {
        Text(text).font(.inter(32, .heavy)).frame(maxWidth: .infinity, alignment: .leading)
    }
}

struct GroupRow: View {
    let group: TrackGroup
    var round = false

    var body: some View {
        HStack(spacing: 12) {
            if round {
                CoverImage(id: group.tracks[0].id, small: true).frame(width: 52, height: 52).clipShape(Circle())
            } else {
                ArtworkView(id: group.tracks[0].id, size: 52)
            }
            VStack(alignment: .leading, spacing: 3) {
                Text(shownName(group.name)).font(.inter(15, .semibold)).lineLimit(1)
                Text(summaryText(group.tracks)).font(.inter(12, .medium)).foregroundStyle(Theme.dim)
            }
            Spacer()
            Image(systemName: "chevron.right").font(.system(size: 12, weight: .bold)).foregroundStyle(Theme.dim)
        }
        .foregroundStyle(.white)
        .contentShape(Rectangle())
    }
}

struct AlbumGrid: View {
    let albums: [TrackGroup]
    private let columns = [GridItem(.flexible(), spacing: 14), GridItem(.flexible(), spacing: 14)]

    var body: some View {
        LazyVGrid(columns: columns, spacing: 18) {
            ForEach(albums) { album in
                NavigationLink(value: Route.album(album.name)) {
                    VStack(alignment: .leading, spacing: 4) {
                        CoverImage(id: album.tracks[0].id, iconSize: 40)
                            .aspectRatio(1, contentMode: .fit)
                            .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
                        Text(shownName(album.name)).font(.inter(14, .bold)).lineLimit(1)
                        Text(shownName(album.tracks[0].artist)).font(.inter(12, .medium)).foregroundStyle(Theme.dim).lineLimit(1)
                    }
                    .foregroundStyle(.white)
                }
                .buttonStyle(PressStyle())
            }
        }
    }
}

struct SearchView: View {
    @EnvironmentObject var library: Library
    @EnvironmentObject var player: Player
    @State private var text = ""
    private let columns = [GridItem(.flexible(), spacing: 12), GridItem(.flexible(), spacing: 12)]

    private func matches(_ value: String) -> Bool { value.localizedStandardContains(text) }

    var body: some View {
        ScrollView(showsIndicators: false) {
            LazyVStack(spacing: 16) {
                ScreenTitle(text: tr("Buscar"))
                SearchField(prompt: tr("Canciones, artistas, álbumes…"), text: $text)
                if text.isEmpty { explore } else { results }
            }
            .padding(.horizontal, 20)
            .padding(.top, 8)
            .padding(.bottom, 170)
        }
        .scrollDismissesKeyboard(.immediately)
        .background(Theme.background)
    }

    @ViewBuilder private var explore: some View {
        if !library.genres.isEmpty {
            SectionTitle(title: tr("Explorar géneros"))
            LazyVGrid(columns: columns, spacing: 12) {
                ForEach(library.genres) { genre in
                    NavigationLink(value: Route.genre(genre.name)) { genreTile(genre) }
                        .buttonStyle(PressStyle())
                }
            }
        }
        if !library.artists.isEmpty {
            SectionTitle(title: tr("Artistas"))
            ForEach(library.artists) { artist in
                NavigationLink(value: Route.artist(artist.name)) { GroupRow(group: artist, round: true) }
                    .buttonStyle(PressStyle())
            }
        }
    }

    private func genreTile(_ genre: TrackGroup) -> some View {
        let palette = Palette.placeholder(genre.name)
        return Text(shownName(genre.name))
            .font(.inter(16, .bold))
            .foregroundStyle(.white)
            .lineLimit(2)
            .padding(14)
            .frame(maxWidth: .infinity, minHeight: 90, alignment: .bottomLeading)
            .background(LinearGradient(colors: [palette.main, palette.dark], startPoint: .topLeading, endPoint: .bottomTrailing),
                        in: RoundedRectangle(cornerRadius: 20, style: .continuous))
    }

    @ViewBuilder private var results: some View {
        let songs = library.tracks.filter { matches($0.title) || matches($0.artist) || matches($0.album) }
        let artists = library.artists.filter { matches($0.name) }
        let albums = library.albums.filter { matches($0.name) }
        if songs.isEmpty && artists.isEmpty && albums.isEmpty {
            Text(tr("Sin resultados")).font(.inter(15, .medium)).foregroundStyle(Theme.dim).padding(.top, 40)
        }
        if !artists.isEmpty {
            SectionTitle(title: tr("Artistas"))
            ForEach(artists) { artist in
                NavigationLink(value: Route.artist(artist.name)) { GroupRow(group: artist, round: true) }
                    .buttonStyle(PressStyle())
            }
        }
        if !albums.isEmpty {
            SectionTitle(title: tr("Álbumes"))
            AlbumGrid(albums: albums)
        }
        if !songs.isEmpty {
            SectionTitle(title: tr("Canciones"))
            ForEach(Array(songs.enumerated()), id: \.element.id) { i, track in
                TrackRow(track: track, scope: songs.map(\.id)) { player.play(songs, startAt: i) }
            }
        }
    }
}

enum LibraryFilter: String, CaseIterable {
    case all = "Todo"
    case songs = "Canciones"
    case albums = "Álbumes"
    case artists = "Artistas"
    case playlists = "Listas"
    case genres = "Géneros"
    case history = "Historial"
}

struct LibraryView: View {
    @EnvironmentObject var library: Library
    @EnvironmentObject var player: Player
    @EnvironmentObject var ui: UIState
    @State private var text = ""
    @State private var filter = LibraryFilter.all
    @State private var creating = false
    @State private var name = ""
    private let columns = [GridItem(.flexible(), spacing: 12), GridItem(.flexible(), spacing: 12)]

    private func matches(_ value: String) -> Bool { text.isEmpty || value.localizedStandardContains(text) }

    var body: some View {
        ScrollView(showsIndicators: false) {
            LazyVStack(spacing: 16) {
                HStack {
                    ScreenTitle(text: tr("Biblioteca"))
                    Button { ui.importing = true } label: { CircleIcon(name: "plus") }
                        .buttonStyle(PressStyle())
                }
                SearchField(prompt: tr("Buscar en tu biblioteca"), text: $text)
                chips
                if library.scanning { ProgressView() }
                section
            }
            .padding(.horizontal, 20)
            .padding(.top, 8)
            .padding(.bottom, 170)
        }
        .scrollDismissesKeyboard(.immediately)
        .refreshable { await library.scan() }
        .onChange(of: filter) { _ in ui.selection = nil }
        .background(Theme.background)
        .alert(tr("Nueva lista"), isPresented: $creating) {
            TextField(tr("Nombre"), text: $name)
            Button(tr("Crear")) { library.createPlaylist(name) }
            Button(tr("Cancelar"), role: .cancel) {}
        }
    }

    private var chips: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(LibraryFilter.allCases, id: \.self) { item in
                    Chip(title: tr(item.rawValue), selected: filter == item) { filter = item }
                }
            }
        }
    }

    @ViewBuilder private var section: some View {
        switch filter {
        case .all: overview
        case .songs: songList(library.tracks.filter { matches($0.title) || matches($0.artist) })
        case .albums: AlbumGrid(albums: library.albums.filter { matches($0.name) })
        case .artists:
            ForEach(library.artists.filter { matches($0.name) }) { group in
                NavigationLink(value: Route.artist(group.name)) { GroupRow(group: group, round: true) }
                    .buttonStyle(PressStyle())
            }
        case .playlists: playlistGrid
        case .genres:
            ForEach(library.genres.filter { matches($0.name) }) { group in
                NavigationLink(value: Route.genre(group.name)) { GroupRow(group: group) }
                    .buttonStyle(PressStyle())
            }
        case .history: songList(library.history.filter { matches($0.title) || matches($0.artist) })
        }
    }

    @ViewBuilder private var overview: some View {
        ImportCard()
        SectionTitle(title: tr("Toda tu música"))
        LazyVGrid(columns: columns, spacing: 12) {
            stat(tr("Canciones"), "music.note", library.tracks.count, .allSongs)
            stat(tr("Favoritos"), "heart.fill", library.favorites.count, .liked)
            stat(tr("Más escuchadas"), "flame.fill", library.mostPlayed.count, .topPlayed)
            stat(tr("Recientes"), "clock.fill", library.recentlyAdded.count, .recentlyAdded)
        }
        SectionTitle(title: tr("Listas"))
        playlistGrid
    }

    private func stat(_ title: String, _ icon: String, _ count: Int, _ route: Route) -> some View {
        NavigationLink(value: route) {
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 6) {
                    Image(systemName: icon).font(.system(size: 13, weight: .bold)).foregroundStyle(.tint)
                    Text(title).font(.inter(13, .semibold)).lineLimit(1)
                }
                Text("\(count)").font(.inter(28, .bold)).foregroundStyle(Theme.dim)
            }
            .foregroundStyle(.white)
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Theme.card, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
        }
        .buttonStyle(PressStyle())
    }

    private var playlistGrid: some View {
        LazyVGrid(columns: columns, spacing: 12) {
            Button { name = ""; creating = true } label: { playlistCard(tr("Nueva lista"), "plus", tr("Crear")) }
                .buttonStyle(PressStyle())
            NavigationLink(value: Route.liked) {
                playlistCard(tr("Favoritos"), "heart.fill", songCount(library.favorites.count))
            }
            .buttonStyle(PressStyle())
            ForEach(library.data.playlists.filter { matches($0.name) }) { list in
                NavigationLink(value: Route.playlist(list.id)) {
                    playlistCard(list.name, "music.note.list", songCount(list.trackIDs.count))
                }
                .buttonStyle(PressStyle())
            }
        }
    }

    private func playlistCard(_ title: String, _ icon: String, _ subtitle: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Image(systemName: icon).font(.system(size: 22, weight: .bold)).foregroundStyle(.tint)
            Spacer(minLength: 16)
            Text(title).font(.inter(14, .bold)).lineLimit(1)
            Text(subtitle).font(.inter(12, .medium)).foregroundStyle(Theme.dim)
        }
        .foregroundStyle(.white)
        .padding(14)
        .frame(maxWidth: .infinity, minHeight: 110, alignment: .leading)
        .background(Theme.card, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
    }

    @ViewBuilder private func songList(_ songs: [Track]) -> some View {
        if !songs.isEmpty {
            HStack {
                Button { player.play(songs, shuffle: false) } label: { Label(tr("Reproducir"), systemImage: "play.fill") }
                    .buttonStyle(PillStyle())
                Button { player.playShuffled(songs) } label: { CircleIcon(name: "shuffle") }
                    .buttonStyle(PressStyle())
                Button { ui.selection = TrackSelection(ids: [], scope: songs.map(\.id)) } label: {
                    CircleIcon(name: "checkmark.circle")
                }
                .buttonStyle(PressStyle())
                .accessibilityLabel(tr("Seleccionar"))
                Spacer()
            }
        }
        ForEach(Array(songs.enumerated()), id: \.element.id) { i, track in
            TrackRow(track: track, scope: songs.map(\.id)) { player.play(songs, startAt: i) }
        }
    }
}
