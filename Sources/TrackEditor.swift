import PhotosUI
import RhythMuseCore
import SwiftUI
import UniformTypeIdentifiers

struct TrackEditor: View {
    @EnvironmentObject var library: Library
    @EnvironmentObject var player: Player
    @Environment(\.dismiss) var dismiss
    let track: Track
    @State var title = ""
    @State var artist = ""
    @State var album = ""
    @State var genre = ""
    @State var photo: PhotosPickerItem? = nil
    @State var picking = false
    @State var results: [CoverResult] = []
    @State var busy = false
    @State var message = ""

    let columns = [GridItem(.adaptive(minimum: 92), spacing: 10)]

    var body: some View {
        NavigationStack {
            Form {
                Section(tr("Datos")) {
                    field("Título", $title)
                    field("Artista", $artist)
                    field("Álbum", $album)
                    field("Género", $genre)
                    Button(tr("Usar los datos del archivo")) {
                        if let raw = library.rawTrack(track.id) {
                            title = raw.title
                            artist = raw.artist
                            album = raw.album
                            genre = raw.genre ?? ""
                        }
                    }
                }
                coverSection
                Section(tr("Archivo")) {
                    Text(track.qualityText)
                    Text(track.id).font(.footnote).foregroundStyle(.secondary)
                }
            }
            .navigationTitle(tr("Editar información"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button(tr("Cancelar")) { dismiss() } }
                ToolbarItem(placement: .confirmationAction) { Button(tr("Guardar")) { save() } }
            }
        }
        .onAppear {
            title = track.title
            artist = track.artist
            album = track.album
            genre = track.genre ?? ""
        }
        .onChange(of: photo) { item in
            guard let item else { return }
            Task {
                if let bytes = try? await item.loadTransferable(type: Data.self) { apply(bytes) }
                photo = nil
            }
        }
    }

    private var coverSection: some View {
        Section {
            HStack {
                Spacer()
                ArtworkView(id: track.id, size: 150)
                Spacer()
            }
            PhotosPicker(selection: $photo, matching: .images) { Text(tr("Elegir de Fotos")) }
            Button(tr("Elegir de Archivos")) { picking = true }
                .fileImporter(isPresented: $picking, allowedContentTypes: [.image]) { result in
                    guard case .success(let url) = result else { return }
                    let access = url.startAccessingSecurityScopedResource()
                    defer { if access { url.stopAccessingSecurityScopedResource() } }
                    if let bytes = try? Data(contentsOf: url) { apply(bytes) }
                }
            Button(tr("Buscar en internet")) { search() }.disabled(busy)
            if library.hasCustomCover(track.id) {
                Button(tr("Quitar portada elegida"), role: .destructive) {
                    library.removeCover(for: track.id)
                    player.refreshCurrent()
                }
            }
            if busy { ProgressView() }
            if !message.isEmpty { Text(message).font(.footnote).foregroundStyle(.secondary) }
            if !results.isEmpty {
                LazyVGrid(columns: columns, spacing: 10) {
                    ForEach(results) { result in
                        Button { download(result) } label: { thumbnail(result) }
                            .buttonStyle(.plain)
                            .accessibilityLabel(result.title)
                    }
                }
            }
        } header: {
            Text(tr("Portada"))
        } footer: {
            Text(tr("La búsqueda usa MusicBrainz y Cover Art Archive. No todas las ediciones tienen imagen."))
        }
    }

    private func thumbnail(_ result: CoverResult) -> some View {
        AsyncImage(url: result.thumbnail) { phase in
            if let image = phase.image {
                image.resizable().scaledToFill()
            } else if phase.error != nil {
                Image(systemName: "photo").foregroundStyle(.secondary)
            } else {
                ProgressView()
            }
        }
        .frame(width: 92, height: 92)
        .background(Theme.chip)
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
    }

    private func field(_ name: String, _ text: Binding<String>) -> some View {
        HStack {
            Text(tr(name)).foregroundStyle(.secondary).frame(width: 80, alignment: .leading)
            TextField(tr(name), text: text)
        }
    }

    private func apply(_ bytes: Data) {
        if library.setCover(bytes, for: track.id) {
            message = tr("Portada cambiada")
            player.refreshCurrent()
        } else {
            message = tr("No se pudo leer la imagen")
        }
    }

    private func search() {
        busy = true
        message = ""
        results = []
        Task {
            do {
                results = try await CoverSearch.search(title: title, artist: artist, album: album)
                if results.isEmpty { message = tr("Sin resultados") }
            } catch {
                message = tr("No se pudo conectar") + ": " + error.localizedDescription
            }
            busy = false
        }
    }

    private func download(_ result: CoverResult) {
        guard let url = result.full else { return }
        busy = true
        message = ""
        Task {
            if let (bytes, response) = try? await URLSession.shared.data(from: url),
               (response as? HTTPURLResponse)?.statusCode == 200 {
                apply(bytes)
            } else {
                message = tr("Esa edición no tiene portada disponible")
            }
            busy = false
        }
    }

    private func save() {
        library.saveEdit(track.id, title: title, artist: artist, album: album, genre: genre)
        player.refreshCurrent()
        dismiss()
    }
}
