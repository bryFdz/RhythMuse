import SwiftUI
import UniformTypeIdentifiers

struct RootView: View {
    @EnvironmentObject var library: Library
    @EnvironmentObject var player: Player
    @EnvironmentObject var ui: UIState
    @AppStorage("accent2") private var accent = 0

    var body: some View {
        ZStack(alignment: .bottom) {
            Theme.background.ignoresSafeArea()
            ForEach(AppTab.allCases, id: \.self) { tab in
                TabStack(tab: tab)
                    .opacity(ui.tab == tab ? 1 : 0)
                    .allowsHitTesting(ui.tab == tab)
                    .accessibilityHidden(ui.tab != tab)
            }
            if ui.selection != nil {
                SelectionBar()
            } else {
                BottomBars()
            }
            if ui.showPlayer && player.current != nil {
                NowPlayingView()
                    // The full screen height: .move(edge:) ignores the safe areas the background
                    // bleeds into, and left a strip behind before removing the view.
                    .transition(.offset(y: UIScreen.main.bounds.height))
                    .zIndex(2)
            }
        }
        .overlay(alignment: .top) {
            if library.dataProblem && !ui.showPlayer {
                DataProblemCard(title: tr("No se pudieron leer tus favoritos y listas"), fileName: "userdata-ilegible",
                                bytes: library.unreadableUserData, hasLastGood: library.hasLastGoodUserData,
                                retry: library.retryUserData, restore: library.restoreLastGoodUserData,
                                startFresh: library.startFreshUserData)
                    .padding(12)
            }
        }
        .overlay(alignment: .top) { ToastView() }
        .ignoresSafeArea(.keyboard, edges: .bottom)
        .animation(.spring(response: 0.4, dampingFraction: 0.9), value: ui.showPlayer)
        .animation(.easeInOut(duration: 0.18), value: ui.tab)
        .sheet(item: $ui.editing) { track in
            TrackEditor(track: track)
        }
        .tint(Theme.accent(accent))
        .fileImporter(isPresented: $ui.importing,
                      allowedContentTypes: [.audio, .folder, UTType(filenameExtension: "lrc") ?? .plainText],
                      allowsMultipleSelection: true) { result in
            if case .success(let urls) = result {
                Task { await library.importFiles(urls) }
            }
        }
        .confirmationDialog(tr("¿Borrar del teléfono?"),
                            isPresented: Binding(get: { !ui.toDelete.isEmpty }, set: { if !$0 { ui.toDelete = [] } }),
                            titleVisibility: .visible, presenting: ui.toDelete) { list in
            Button(list.count == 1 ? trf("Borrar %@", list.first?.title ?? "") : trf("Borrar %d canciones", list.count),
                   role: .destructive) {
                player.removeFromLibrary(list)
                ui.selection = nil
            }
        }
        .sheet(item: $ui.addToPlaylist) { batch in
            AddToPlaylistSheet(trackIDs: batch.trackIDs)
                .environmentObject(library)
                .environmentObject(ui)
        }
        .onChange(of: ui.tab) { _ in ui.selection = nil }
    }
}

struct TabStack: View {
    @EnvironmentObject var ui: UIState
    let tab: AppTab
    @State private var path: [Route] = []

    var body: some View {
        NavigationStack(path: $path) {
            root
                .toolbar(.hidden, for: .navigationBar)
                .navigationDestination(for: Route.self) { route in
                    RouteView(route: route)
                        .toolbar(.hidden, for: .navigationBar)
                }
        }
        .onChange(of: path) { _ in ui.selection = nil }
        .onChange(of: ui.pending) { route in
            guard let route, ui.tab == tab else { return }
            path.append(route)
            ui.pending = nil
        }
        .onChange(of: ui.reselect) { _ in
            if ui.tab == tab { path = [] }
        }
    }

    @ViewBuilder private var root: some View {
        switch tab {
        case .home: HomeView()
        case .search: SearchView()
        case .library: LibraryView()
        case .settings: SettingsView()
        }
    }
}

struct RouteView: View {
    let route: Route

    var body: some View {
        switch route {
        case .audioLab: AudioLabView()
        case .equalizer: EqualizerView()
        case .customize: CustomizeView()
        case .storage: StorageView()
        case .nodes: NodesView()
        case .sharing: SharingSettingsView()
        case .charts: ChartsView()
        case .tilt: TiltSettingsView()
        default: CollectionView(route: route)
        }
    }
}

// Mini reproductor y barra de navegación flotantes.
struct BottomBars: View {
    @EnvironmentObject var player: Player
    @EnvironmentObject var ui: UIState

    var body: some View {
        VStack(spacing: 8) {
            if player.current != nil {
                MiniPlayer().transition(.move(edge: .bottom).combined(with: .opacity))
            }
            navBar
        }
        .animation(.spring(response: 0.4, dampingFraction: 0.8), value: player.current == nil)
        .padding(.horizontal, 16)
        .padding(.bottom, 2)
        .background {
            LinearGradient(colors: [.clear, .black.opacity(0.85)], startPoint: .top, endPoint: .bottom)
                .ignoresSafeArea()
                .allowsHitTesting(false)
        }
    }

    private var navBar: some View {
        HStack(spacing: 0) {
            item(.home, "house", "house.fill", "Inicio")
            item(.search, "magnifyingglass", "magnifyingglass", "Buscar")
            item(.library, "square.stack", "square.stack.fill", "Biblioteca")
            item(.settings, "slider.horizontal.3", "slider.horizontal.3", "Ajustes")
        }
        .padding(6)
        .frame(height: 64)
        .background(.ultraThinMaterial, in: Capsule())
        .overlay(Capsule().stroke(Color.white.opacity(0.08)))
        .padding(.horizontal, 8)
    }

    private func item(_ tab: AppTab, _ icon: String, _ filled: String, _ label: String) -> some View {
        let selected = ui.tab == tab
        return Button {
            if selected { ui.reselect += 1 } else { ui.tab = tab }
        } label: {
            Image(systemName: selected ? filled : icon)
                .font(.system(size: 21, weight: selected ? .bold : .regular))
                .foregroundStyle(selected ? Color.white : Theme.dim)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(selected ? Color.white.opacity(0.13) : Color.clear, in: Capsule())
                .contentShape(Capsule())
        }
        .buttonStyle(PressStyle())
        .accessibilityLabel(tr(label))
    }
}

struct MiniPlayer: View {
    @EnvironmentObject var player: Player
    @EnvironmentObject var ui: UIState

    var body: some View {
        if let track = player.current {
            HStack(spacing: 12) {
                ArtworkView(id: track.id, size: 48)
                VStack(alignment: .leading, spacing: 2) {
                    Text(track.title).font(.inter(14, .bold)).lineLimit(1)
                    Text(shownName(track.artist)).font(.inter(12, .medium)).foregroundStyle(Theme.dim).lineLimit(1)
                }
                Spacer(minLength: 0)
                Button { player.toggle() } label: {
                    PlayPauseGlyph(playing: player.isPlaying, height: 19).frame(width: 40, height: 44)
                }
                .buttonStyle(PressStyle())
                Button { player.next() } label: {
                    SkipGlyph(height: 15).frame(width: 40, height: 44)
                }
                .buttonStyle(PressStyle())
            }
            .foregroundStyle(.white)
            .padding(.horizontal, 8)
            .frame(height: 64)
            .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 22, style: .continuous).stroke(Color.white.opacity(0.08)))
            .contentShape(Rectangle())
            .onTapGesture { ui.showPlayer = true }
            .gesture(DragGesture(minimumDistance: 30).onEnded { value in
                if value.translation.height < -40 { ui.showPlayer = true }
                else if value.translation.width < -50 { player.next() }
                else if value.translation.width > 50 { player.previous() }
            })
        }
    }
}

struct AddToPlaylistSheet: View {
    @EnvironmentObject var library: Library
    @EnvironmentObject var ui: UIState
    @Environment(\.dismiss) private var dismiss
    let trackIDs: [String]
    @State private var name = ""

    var body: some View {
        NavigationStack {
            List {
                Section(tr("Nueva lista")) {
                    HStack {
                        TextField(tr("Nombre"), text: $name)
                        Button(tr("Crear")) {
                            library.createPlaylist(name, with: trackIDs)
                            finish()
                        }
                        .disabled(name.trimmingCharacters(in: .whitespaces).isEmpty)
                    }
                }
                Section(tr("Tus listas")) {
                    ForEach(library.data.playlists) { list in
                        Button(list.name) {
                            library.add(trackIDs, to: list.id)
                            finish()
                        }
                    }
                }
            }
            .navigationTitle(tr("Añadir a una lista"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { Button(tr("Cerrar")) { dismiss() } }
        }
        .presentationDetents([.medium, .large])
    }

    private func finish() {
        ui.selection = nil
        dismiss()
    }
}

// Replaces the bottom bars while songs are selected.
struct SelectionBar: View {
    @EnvironmentObject var library: Library
    @EnvironmentObject var player: Player
    @EnvironmentObject var ui: UIState

    var body: some View {
        let selection = ui.selection ?? TrackSelection(ids: [], scope: [])
        let ids = selection.ordered
        let allFavorite = !ids.isEmpty && ids.allSatisfy { library.isFavorite($0) }
        return VStack(spacing: 10) {
            HStack {
                Button(tr("Cancelar")) { ui.selection = nil }
                    .buttonStyle(TextPressStyle())
                Spacer()
                Text(songCount(ids.count)).font(.inter(14, .bold))
                Spacer()
                Button(tr("Todas")) { ui.selection?.ids.formUnion(selection.scope) }
                    .buttonStyle(TextPressStyle())
            }
            .font(.inter(14, .semibold))
            HStack(spacing: 0) {
                action("text.insert", "Siguiente") { player.playNext(ids); ui.selection = nil }
                action("text.append", "A la cola") { player.addToQueue(ids); ui.selection = nil }
                action(allFavorite ? "heart.slash" : "heart", "Favorito") {
                    library.setFavorite(ids, !allFavorite)
                    ui.selection = nil
                }
                action("plus.circle", "Lista") { ui.addToPlaylist = TrackBatch(trackIDs: ids) }
                if let playlistID = selection.playlistID {
                    action("minus.circle", "Quitar") {
                        library.remove(selection.ids, from: playlistID)
                        ui.selection = nil
                    }
                }
                action("trash", "Borrar") { ui.toDelete = library.tracks(ids) }
            }
            .disabled(ids.isEmpty)
        }
        .foregroundStyle(.white)
        .padding(14)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 26, style: .continuous))
        .padding(.horizontal, 16)
        .padding(.bottom, 2)
    }

    private func action(_ icon: String, _ label: String, _ run: @escaping () -> Void) -> some View {
        Button(action: run) {
            VStack(spacing: 4) {
                Image(systemName: icon).font(.system(size: 19)).frame(height: 24)
                Text(tr(label)).font(.inter(10, .semibold)).lineLimit(1).minimumScaleFactor(0.7)
            }
            .frame(maxWidth: .infinity)
            .contentShape(Rectangle())
        }
        .buttonStyle(PressStyle())
    }
}
