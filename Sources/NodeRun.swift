import RhythMuseCore
import SwiftUI

struct FlowRunView: View {
    let nodes: [FlowNode]
    let start: FlowNode
    @EnvironmentObject var library: Library
    @Environment(\.dismiss) private var dismiss
    @State private var query = ""
    @State private var results: [FlowItem] = []
    @State private var fileList: [FlowItem]? = nil
    @State private var busy = false
    @State private var message = ""
    @State private var saved: Set<UUID> = []
    @State private var artist = ""
    @State private var title = ""
    @State private var sending: SongRef? = nil

    private func node(_ id: UUID?) -> FlowNode? { nodes.first { $0.id == id } }
    private var filesNode: FlowNode? { node(start.next).flatMap { $0.kind == .files ? $0 : nil } }
    private var matchNode: FlowNode? { node(start.next).flatMap { $0.kind.isSource ? $0 : nil } }
    private var downloadNode: FlowNode? {
        let after = node(filesNode?.next ?? start.next)
        return after?.kind == .download ? after : nil
    }

    var body: some View {
        NavigationStack {
            List {
                if start.kind == .song {
                    if matchNode == nil {
                        Text(tr("Sin conectar a una fuente de música"))
                    } else {
                        TextField(tr("Artista"), text: $artist)
                        TextField(tr("Título"), text: $title)
                        Button(tr("Enviar a…")) {
                            sending = SongRef(title: title.trimmingCharacters(in: .whitespaces),
                                              artist: artist.trimmingCharacters(in: .whitespaces))
                        }
                        .disabled(title.trimmingCharacters(in: .whitespaces).isEmpty)
                    }
                } else if start.kind == .link {
                    Text(start.url).font(.footnote).textSelection(.enabled)
                    if let target = downloadNode {
                        Button(tr("Descargar")) {
                            let address = URL(string: start.url)
                            let title = address?.deletingPathExtension().lastPathComponent ?? "Track"
                            let item = FlowItem(key: start.url, title: title, artist: "", audio: address)
                            work { try await keep(item, in: target); message = tr("Guardada en tu biblioteca") }
                        }
                        .disabled(busy)
                    } else {
                        Text(tr("Sin conectar a una descarga"))
                    }
                } else if fileList == nil {
                    TextField(tr("Buscar"), text: $query)
                        .submitLabel(.search)
                        .onSubmit { work { results = try await FlowRunner.search(start, query: query) } }
                } else {
                    Button(tr("Volver a los resultados")) { fileList = nil; message = "" }
                }
                if busy { ProgressView() }
                if !message.isEmpty { Text(message).font(.footnote).foregroundStyle(.secondary) }
                ForEach(fileList ?? results) { item in row(item) }
            }
            .navigationTitle(start.name)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { Button(tr("Cerrar")) { dismiss() } }
            .sheet(item: $sending) { SendView(song: $0, matcher: matchNode?.id) }
        }
    }

    private func row(_ item: FlowItem) -> some View {
        HStack {
            VStack(alignment: .leading) {
                Text(item.title.isEmpty ? item.key : item.title).lineLimit(2)
                if !item.artist.isEmpty { Text(item.artist).font(.caption).foregroundStyle(.secondary) }
            }
            Spacer()
            if fileList == nil, let files = filesNode {
                Button {
                    work {
                        let found = try await FlowRunner.files(files, of: item)
                        fileList = found
                        if found.isEmpty { message = tr("Sin resultados") }
                    }
                } label: { Image(systemName: "chevron.right") }
                .buttonStyle(.borderless)
            } else if matchNode != nil {
                Button { sending = SongRef(title: item.title, artist: item.artist) } label: {
                    Image(systemName: "paperplane")
                }
                .buttonStyle(.borderless)
            } else if let target = downloadNode, item.audio != nil {
                Button { work { try await keep(item, in: target) } } label: {
                    Image(systemName: saved.contains(item.id) ? "checkmark.circle.fill" : "arrow.down.circle")
                }
                .buttonStyle(.borderless)
                .disabled(saved.contains(item.id))
            }
        }
        .disabled(busy)
    }

    private func keep(_ item: FlowItem, in target: FlowNode) async throws {
        let (temporary, name) = try await FlowRunner.download(item, headers: filesNode?.headers ?? start.headers)   // same host, same keys
        let safeFolder = target.folder.components(separatedBy: CharacterSet(charactersIn: "/\\:"))
            .joined(separator: " ").trimmingCharacters(in: CharacterSet(charactersIn: ". "))
        let folder = safeFolder.isEmpty ? library.musicRoot
            : library.musicRoot.appendingPathComponent(safeFolder, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let destination = folder.appendingPathComponent(name)
        if !FileManager.default.fileExists(atPath: destination.path) {
            try FileManager.default.moveItem(at: temporary, to: destination)
        }
        await library.scan()
        saved.insert(item.id)
    }

    private func work(_ job: @escaping () async throws -> Void) {
        guard !busy else { return }
        busy = true
        message = ""
        Task { @MainActor in
            do { try await job() } catch { message = error.localizedDescription }
            busy = false
        }
    }
}
