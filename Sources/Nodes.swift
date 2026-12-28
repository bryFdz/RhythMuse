import SwiftUI

// A tiny flow editor: each node is one step against an HTTP JSON API.
// Search -> (optional) Files -> (optional) Download into the library.

enum NodeKind: String, Codable, CaseIterable {
    case search, files, download

    var title: String {
        switch self {
        case .search: return tr("Búsqueda")
        case .files: return tr("Archivos")
        case .download: return tr("Descarga")
        }
    }

    var icon: String {
        switch self {
        case .search: return "magnifyingglass"
        case .files: return "doc.on.doc"
        case .download: return "arrow.down.circle"
        }
    }
}

struct FlowNode: Identifiable, Codable, Equatable {
    var id = UUID()
    var kind: NodeKind
    var name: String
    var url = ""              // may contain {query} or {id}
    var headers = ""          // one "Name: value" per line
    var listPath = ""         // where the array is, e.g. response.docs
    var idPath = ""
    var titlePath = ""
    var artistPath = ""
    var audioPath = ""        // direct audio URL in each search result
    var namePath = ""         // file name in each file entry
    var audioURL = ""         // template with {id} and {name}
    var extensions = "mp3,m4a,flac"
    var folder = "Downloads"
    var x: Double = 20
    var y: Double = 20
    var next: UUID? = nil
}

struct FlowItem: Identifiable {
    let id = UUID()
    var key: String
    var title: String
    var artist: String
    var audio: URL?
}

enum FlowError: LocalizedError {
    case badURL, status(Int), noList(String), notAudio

    var errorDescription: String? {
        switch self {
        case .badURL: return tr("La dirección del nodo no es válida")
        case .status(let code): return trf("El servidor respondió con el error %d", code)
        case .noList(let path): return trf("No se encontró la lista «%@» en la respuesta", path)
        case .notAudio: return tr("El archivo no es un audio compatible")
        }
    }
}

enum FlowRunner {
    static let audioTypes = ["mp3", "m4a", "aac", "flac", "wav", "aif", "aiff", "caf"]

    static func value(_ object: Any?, _ path: String) -> Any? {
        var current = object
        for part in path.split(separator: ".") {
            if let dictionary = current as? [String: Any] {
                current = dictionary[String(part)]
            } else if let array = current as? [Any], let i = Int(part), array.indices.contains(i) {
                current = array[i]
            } else {
                return nil
            }
        }
        return current
    }

    static func text(_ object: Any?, _ path: String) -> String {
        guard !path.isEmpty else { return "" }
        let found = value(object, path)
        if let text = found as? String { return text }
        if let number = found as? NSNumber { return number.stringValue }
        if let list = found as? [Any], let first = list.first { return "\(first)" }
        return ""
    }

    static func fill(_ template: String, _ values: [String: String]) -> String {
        var result = template
        for (key, value) in values {
            var allowed = CharacterSet.alphanumerics
            allowed.insert(charactersIn: key == "name" ? "-._~/" : "-._~")
            result = result.replacingOccurrences(of: "{\(key)}",
                                                 with: value.addingPercentEncoding(withAllowedCharacters: allowed) ?? "")
        }
        return result
    }

    static func request(_ address: String, headers: String) throws -> URLRequest {
        guard let url = URL(string: address), ["http", "https"].contains(url.scheme?.lowercased() ?? "") else {
            throw FlowError.badURL
        }
        var request = URLRequest(url: url, timeoutInterval: 30)
        request.setValue("RhythMuse/2.3 (https://github.com/bryFdz/RhythMuse)", forHTTPHeaderField: "User-Agent")
        for line in headers.split(separator: "\n") {
            let parts = line.split(separator: ":", maxSplits: 1).map { $0.trimmingCharacters(in: .whitespaces) }
            if parts.count == 2 { request.setValue(parts[1], forHTTPHeaderField: parts[0]) }
        }
        return request
    }

    private static func check(_ response: URLResponse) throws {
        if let code = (response as? HTTPURLResponse)?.statusCode, !(200..<300).contains(code) {
            throw FlowError.status(code)
        }
    }

    private static func list(_ node: FlowNode, address: String) async throws -> [Any] {
        let (bytes, response) = try await URLSession.shared.data(for: request(address, headers: node.headers))
        try check(response)
        let json = try JSONSerialization.jsonObject(with: bytes)
        let found = node.listPath.isEmpty ? json : value(json, node.listPath)
        guard let array = found as? [Any] else { throw FlowError.noList(node.listPath) }
        return array
    }

    static func search(_ node: FlowNode, query: String) async throws -> [FlowItem] {
        try await list(node, address: fill(node.url, ["query": query])).map { entry in
            FlowItem(key: text(entry, node.idPath), title: text(entry, node.titlePath),
                     artist: text(entry, node.artistPath), audio: URL(string: text(entry, node.audioPath)))
        }
    }

    static func files(_ node: FlowNode, of item: FlowItem) async throws -> [FlowItem] {
        let allowed = node.extensions.lowercased().split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }
        return try await list(node, address: fill(node.url, ["id": item.key])).compactMap { entry in
            let name = text(entry, node.namePath)
            guard allowed.contains((name as NSString).pathExtension.lowercased()) else { return nil }
            let title = ((name as NSString).lastPathComponent as NSString).deletingPathExtension
            return FlowItem(key: item.key, title: title, artist: item.artist,
                            audio: URL(string: fill(node.audioURL, ["id": item.key, "name": name])))
        }
    }

    // Returns the temporary file and the name it should have in the library.
    static func download(_ item: FlowItem, headers: String) async throws -> (URL, String) {
        guard let address = item.audio else { throw FlowError.badURL }
        let ext = address.pathExtension.lowercased()
        guard audioTypes.contains(ext) else { throw FlowError.notAudio }
        let (file, response) = try await URLSession.shared.download(for: request(address.absoluteString, headers: headers))
        try check(response)
        let label = [item.artist, item.title].filter { !$0.isEmpty }.joined(separator: " - ")
        var clean = label.components(separatedBy: CharacterSet(charactersIn: "/\\:?%*|\"<>\n")).joined(separator: " ")
        clean = String(clean.drop(while: { $0 == "." || $0 == " " }).prefix(80))
        if clean.isEmpty { clean = "Track" }
        return (file, clean + "." + ext)
    }
}

@MainActor
final class FlowStore: ObservableObject {
    @Published var nodes: [FlowNode] = [] { didSet { save() } }

    private let file = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("nodes.json")

    init() {
        if let bytes = try? Data(contentsOf: file), let saved = try? JSONDecoder().decode([FlowNode].self, from: bytes) {
            nodes = saved
        } else {
            addInternetArchive()
        }
    }

    private func save() {
        try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? JSONEncoder().encode(nodes).write(to: file, options: .atomic)
    }

    private var freeRow: Double { (nodes.map(\.y).max() ?? -100) + 120 }

    func add(_ kind: NodeKind) {
        nodes.append(FlowNode(kind: kind, name: kind.title, x: 20, y: min(freeRow, 440)))
    }

    func remove(_ id: UUID) {
        nodes.removeAll { $0.id == id }
        for i in nodes.indices where nodes[i].next == id { nodes[i].next = nil }
    }

    func addInternetArchive() {
        let row = nodes.isEmpty ? 10 : min(freeRow, 440)
        var save = FlowNode(kind: .download, name: tr("Descarga"), x: 20, y: row + 220)
        save.folder = "Internet Archive"
        var files = FlowNode(kind: .files, name: tr("Archivos"), x: 130, y: row + 110)
        files.url = "https://archive.org/metadata/{id}"
        files.listPath = "files"
        files.namePath = "name"
        files.audioURL = "https://archive.org/download/{id}/{name}"
        files.next = save.id
        var search = FlowNode(kind: .search, name: "Internet Archive", x: 20, y: row)
        search.url = "https://archive.org/advancedsearch.php?q={query}%20AND%20mediatype%3Aaudio"
            + "&fl%5B%5D=identifier&fl%5B%5D=title&fl%5B%5D=creator&rows=25&output=json"
        search.listPath = "response.docs"
        search.idPath = "identifier"
        search.titlePath = "title"
        search.artistPath = "creator"
        search.next = files.id
        nodes += [search, files, save]
    }

    func addPreviews() {
        let row = nodes.isEmpty ? 10 : min(freeRow, 440)
        var save = FlowNode(kind: .download, name: tr("Descarga"), x: 130, y: row + 110)
        save.folder = "Previews"
        var search = FlowNode(kind: .search, name: "iTunes 30 s", x: 20, y: row)
        search.url = "https://itunes.apple.com/search?term={query}&media=music&limit=25"
        search.listPath = "results"
        search.idPath = "trackId"
        search.titlePath = "trackName"
        search.artistPath = "artistName"
        search.audioPath = "previewUrl"
        search.next = save.id
        nodes += [search, save]
    }
}

// MARK: Screen

struct NodesView: View {
    @StateObject private var store = FlowStore()
    @State private var editing: FlowNode? = nil
    @State private var running: FlowNode? = nil
    @State private var dragged: (id: UUID, offset: CGSize)? = nil

    private let cardSize = CGSize(width: 190, height: 76)

    var body: some View {
        VStack(spacing: 10) {
            HStack {
                BackButton()
                Text(tr("Nodos")).font(.inter(24, .heavy))
                Spacer()
                Menu {
                    ForEach(NodeKind.allCases, id: \.self) { kind in
                        Button { store.add(kind) } label: { Label(kind.title, systemImage: kind.icon) }
                    }
                    Divider()
                    Button("Internet Archive") { store.addInternetArchive() }
                    Button("iTunes 30 s") { store.addPreviews() }
                } label: {
                    CircleIcon(name: "plus")
                }
            }
            Text(tr("Toca un nodo para editarlo y arrástralo para moverlo. Pulsa ▶ en un nodo de búsqueda."))
                .font(.inter(12, .medium))
                .foregroundStyle(Theme.dim)
                .frame(maxWidth: .infinity, alignment: .leading)
            canvas
        }
        .padding(.horizontal, 20)
        .padding(.top, 8)
        .padding(.bottom, 160)
        .background(Theme.background)
        .sheet(item: $editing) { node in NodeEditor(store: store, node: node) }
        .sheet(item: $running) { node in FlowRunView(nodes: store.nodes, start: node) }
    }

    private func position(_ node: FlowNode, in size: CGSize) -> CGPoint {
        var x = CGFloat(node.x), y = CGFloat(node.y)
        if let dragged, dragged.id == node.id {
            x += dragged.offset.width
            y += dragged.offset.height
        }
        return CGPoint(x: min(max(x, 0), max(size.width - cardSize.width, 0)),
                       y: min(max(y, 0), max(size.height - cardSize.height, 0)))
    }

    private var canvas: some View {
        GeometryReader { geo in
            ZStack(alignment: .topLeading) {
                Path { path in
                    for node in store.nodes {
                        guard let next = node.next, let target = store.nodes.first(where: { $0.id == next }) else { continue }
                        let a = position(node, in: geo.size), b = position(target, in: geo.size)
                        let from = CGPoint(x: a.x + cardSize.width / 2, y: a.y + cardSize.height)
                        let to = CGPoint(x: b.x + cardSize.width / 2, y: b.y)
                        path.move(to: from)
                        path.addCurve(to: to, control1: CGPoint(x: from.x, y: from.y + 40),
                                      control2: CGPoint(x: to.x, y: to.y - 40))
                    }
                }
                .stroke(.tint, lineWidth: 2)
                ForEach(store.nodes) { node in
                    card(node)
                        .offset(x: position(node, in: geo.size).x, y: position(node, in: geo.size).y)
                        .gesture(DragGesture(minimumDistance: 8, coordinateSpace: .global)
                            .onChanged { dragged = (node.id, $0.translation) }
                            .onEnded { value in
                                dragged = (node.id, value.translation)
                                let end = position(node, in: geo.size)
                                dragged = nil
                                if let i = store.nodes.firstIndex(where: { $0.id == node.id }) {
                                    var moved = store.nodes[i]
                                    moved.x = Double(end.x)
                                    moved.y = Double(end.y)
                                    store.nodes[i] = moved
                                }
                            })
                }
            }
        }
        .background(Color.white.opacity(0.04), in: RoundedRectangle(cornerRadius: 20, style: .continuous))
        .clipped()
    }

    private func card(_ node: FlowNode) -> some View {
        HStack(spacing: 8) {
            Image(systemName: node.kind.icon).foregroundStyle(.tint)
            VStack(alignment: .leading, spacing: 2) {
                Text(node.name).font(.inter(13, .bold)).lineLimit(1)
                Text(node.kind.title).font(.inter(11, .medium)).foregroundStyle(Theme.dim)
            }
            Spacer(minLength: 0)
            if node.kind == .search {
                Button { running = node } label: {
                    Image(systemName: "play.fill").frame(width: 34, height: 34)
                }
            }
        }
        .padding(.horizontal, 12)
        .frame(width: cardSize.width, height: cardSize.height)
        .background(Theme.card, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .contentShape(Rectangle())
        .onTapGesture { editing = node }
    }
}

struct NodeEditor: View {
    @ObservedObject var store: FlowStore
    @State var node: FlowNode
    @Environment(\.dismiss) private var dismiss

    private var targets: [FlowNode] {
        store.nodes.filter { other in
            other.id != node.id && (node.kind == .search ? other.kind != .search : other.kind == .download)
        }
    }

    var body: some View {
        NavigationStack {
            Form {
                TextField(tr("Nombre"), text: $node.name)
                if node.kind == .search {
                    field(tr("Dirección de la API (usa {query})"), $node.url)
                    field(tr("Cabeceras (Nombre: valor)"), $node.headers)
                    field(tr("Ruta de la lista"), $node.listPath)
                    field(tr("Ruta del identificador"), $node.idPath)
                    field(tr("Ruta del título"), $node.titlePath)
                    field(tr("Ruta del artista"), $node.artistPath)
                    field(tr("Ruta del audio (si la hay)"), $node.audioPath)
                }
                if node.kind == .files {
                    field(tr("Dirección de la API (usa {id})"), $node.url)
                    field(tr("Cabeceras (Nombre: valor)"), $node.headers)
                    field(tr("Ruta de la lista"), $node.listPath)
                    field(tr("Ruta del nombre de archivo"), $node.namePath)
                    field(tr("Dirección del audio (usa {id} y {name})"), $node.audioURL)
                    field(tr("Extensiones"), $node.extensions)
                }
                if node.kind == .download {
                    field(tr("Carpeta dentro de Music"), $node.folder)
                } else {
                    Picker(tr("Conectar con"), selection: $node.next) {
                        Text(tr("Ninguno")).tag(UUID?.none)
                        ForEach(targets) { Text($0.name).tag(UUID?.some($0.id)) }
                    }
                }
                Button(tr("Borrar nodo"), role: .destructive) {
                    store.remove(node.id)
                    dismiss()
                }
            }
            .navigationTitle(node.kind.title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                Button(tr("Guardar")) {
                    if let i = store.nodes.firstIndex(where: { $0.id == node.id }) { store.nodes[i] = node }
                    dismiss()
                }
            }
        }
    }

    private func field(_ label: String, _ text: Binding<String>) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(label).font(.caption).foregroundStyle(.secondary)
            TextField("", text: text, axis: .vertical)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
        }
    }
}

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

    private func node(_ id: UUID?) -> FlowNode? { nodes.first { $0.id == id } }
    private var filesNode: FlowNode? { node(start.next).flatMap { $0.kind == .files ? $0 : nil } }
    private var downloadNode: FlowNode? {
        let after = node(filesNode?.next ?? start.next)
        return after?.kind == .download ? after : nil
    }

    var body: some View {
        NavigationStack {
            List {
                if fileList == nil {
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
        let (temporary, name) = try await FlowRunner.download(item, headers: filesNode?.headers ?? start.headers)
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
