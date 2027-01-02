import RhythMuseCore
import RhythMusePersistence
import SwiftUI

// Each node is one step against an HTTP JSON API or a direct link.
// Search -> (optional) Files -> (optional) Download into the library; Link -> Download.
// Song (or Search) -> YouTube Music, Spotify or Deezer -> Telegram sends the song link to a chat.

enum NodeKind: String, Codable, CaseIterable {
    case search, files, download, link, song, youtube, spotify, deezer, telegram

    static let sources: [NodeKind] = [.youtube, .spotify, .deezer]
    var isSource: Bool { Self.sources.contains(self) }

    var title: String {
        switch self {
        case .search: return tr("Búsqueda")
        case .files: return tr("Archivos")
        case .download: return tr("Descarga")
        case .link: return tr("Enlace")
        case .song: return tr("Canción")
        case .youtube: return "YouTube Music"
        case .spotify: return "Spotify"
        case .deezer: return "Deezer"
        case .telegram: return "Telegram"
        }
    }

    var icon: String {
        switch self {
        case .search: return "magnifyingglass"
        case .files: return "doc.on.doc"
        case .download: return "arrow.down.circle"
        case .link: return "link"
        case .song: return "music.note"
        case .youtube: return "play.rectangle"
        case .spotify: return "dot.radiowaves.left.and.right"
        case .deezer: return "waveform"
        case .telegram: return "paperplane"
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
    var query = "{artist} {title}"              // music sources: words to search
    var message = "{artist} - {title}\n{link}"   // Telegram: text that is sent
    var chatId = ""                             // Telegram: empty means ask every time
    var chatName = ""
    var x: Double = 20
    var y: Double = 20
    var next: UUID? = nil

    var hasInput: Bool { kind.isSource || [.files, .download, .telegram].contains(kind) }
    var hasOutput: Bool { kind != .download && kind != .telegram }
    var canRun: Bool { [.search, .link, .song].contains(kind) }

    func accepts(_ target: NodeKind) -> Bool {
        switch kind {
        case .search: return target.isSource || [.files, .download].contains(target)
        case .files, .link: return target == .download
        case .song: return target.isSource
        case .youtube, .spotify, .deezer: return target == .telegram
        case .download, .telegram: return false
        }
    }

    // What would make this node fail, in words the user can act on.
    func problems(in nodes: [FlowNode]) -> [String] {
        var list: [String] = []
        if [.search, .files, .link].contains(kind) {
            let sample = url.replacingOccurrences(of: "{query}", with: "a").replacingOccurrences(of: "{id}", with: "a")
            if (try? FlowRunner.request(sample, headers: "")) == nil { list.append(tr("La dirección del nodo no es válida")) }
        }
        let target = nodes.first { $0.id == next }
        if kind == .search {
            if !url.contains("{query}") { list.append(tr("Falta {query} en la dirección: la búsqueda no usará lo que escribas")) }
            if titlePath.isEmpty { list.append(tr("Falta la ruta del título")) }
            if target?.kind == .files && idPath.isEmpty { list.append(tr("Falta la ruta del identificador")) }
            if target?.kind == .download && audioPath.isEmpty { list.append(tr("Falta la ruta del audio")) }
        }
        if kind == .files {
            if !url.contains("{id}") { list.append(tr("Falta {id} en la dirección")) }
            if namePath.isEmpty { list.append(tr("Falta la ruta del nombre de archivo")) }
            if !audioURL.contains("{name}") { list.append(tr("Falta {name} en la dirección del audio")) }
            if target == nil { list.append(tr("Sin conectar a una descarga")) }
        }
        if kind == .link && target == nil { list.append(tr("Sin conectar a una descarga")) }
        if kind == .song && target == nil { list.append(tr("Sin conectar a una fuente de música")) }
        if kind.isSource {
            if kind == .youtube && Keys.youtube.isEmpty { list.append(tr("Falta tu clave de YouTube.")) }
            if kind == .spotify && !Keys.hasSpotify { list.append(tr("Sin claves de Spotify: enviará un enlace de búsqueda")) }
            if !query.contains("{title}") { list.append(tr("Falta {title} en la búsqueda")) }
            if target == nil { list.append(tr("Sin conectar a Telegram")) }
        }
        if kind == .telegram {
            if !Keys.hasTelegram { list.append(tr("Faltan el api_id y el api_hash de Telegram")) }
            if !message.contains("{link}") { list.append(tr("Falta {link} en el mensaje")) }
        }
        return list
    }
}

extension FlowNode {
    // Tolerates hand-written setups that only list the fields they use.
    private enum Stored: String, CodingKey {
        case id, kind, name, url, headers, listPath, idPath, titlePath, artistPath, audioPath, namePath, audioURL,
             extensions, folder, query, message, chatId, chatName, x, y, next
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: Stored.self)
        let kind = try c.decode(NodeKind.self, forKey: .kind)
        self.init(kind: kind, name: try c.decodeIfPresent(String.self, forKey: .name) ?? kind.title)
        func text(_ key: Stored, _ fallback: String) throws -> String {
            try c.decodeIfPresent(String.self, forKey: key) ?? fallback
        }
        id = try c.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        url = try text(.url, "")
        headers = try text(.headers, "")
        listPath = try text(.listPath, "")
        idPath = try text(.idPath, "")
        titlePath = try text(.titlePath, "")
        artistPath = try text(.artistPath, "")
        audioPath = try text(.audioPath, "")
        namePath = try text(.namePath, "")
        audioURL = try text(.audioURL, "")
        extensions = try text(.extensions, "mp3,m4a,flac")
        folder = try text(.folder, "Downloads")
        query = try text(.query, "{artist} {title}")
        message = try text(.message, "{artist} - {title}\n{link}")
        chatId = try text(.chatId, "")
        chatName = try text(.chatName, "")
        x = try c.decodeIfPresent(Double.self, forKey: .x) ?? 20
        y = try c.decodeIfPresent(Double.self, forKey: .y) ?? 20
        next = try c.decodeIfPresent(UUID.self, forKey: .next)
    }
}

struct FlowItem: Identifiable {
    let id = UUID()
    var key: String
    var title: String
    var artist: String
    var audio: URL?
}

enum FlowError: LocalizedError {
    case badURL, status(Int), noList(String), notAudio, unknownLink, unreadableNodes

    var errorDescription: String? {
        switch self {
        case .badURL: return tr("La dirección del nodo no es válida")
        case .status(let code): return trf("El servidor respondió con el error %d", code)
        case .noList(let path): return trf("No se encontró la lista «%@» en la respuesta", path)
        case .notAudio: return tr("El archivo no es un audio compatible")
        case .unknownLink: return tr("El enlace no es un audio ni una API con resultados en JSON")
        case .unreadableNodes: return tr("No se pudieron leer tus nodos")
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

    static let mimeTypes = ["audio/mpeg": "mp3", "audio/mp3": "mp3", "audio/mp4": "m4a", "audio/x-m4a": "m4a",
                            "audio/aac": "aac", "audio/flac": "flac", "audio/x-flac": "flac", "audio/wav": "wav",
                            "audio/x-wav": "wav", "audio/aiff": "aiff", "audio/x-aiff": "aiff", "audio/x-caf": "caf"]

    // Returns the temporary file and the name it should have in the library.
    static func download(_ item: FlowItem, headers: String) async throws -> (URL, String) {
        guard let address = item.audio else { throw FlowError.badURL }
        let (file, response) = try await URLSession.shared.download(for: request(address.absoluteString, headers: headers))
        try check(response)
        var ext = address.pathExtension.lowercased()
        if !audioTypes.contains(ext) {
            ext = mimeTypes[response.mimeType?.lowercased() ?? ""]
                ?? ((response.suggestedFilename ?? "") as NSString).pathExtension.lowercased()
        }
        guard audioTypes.contains(ext) else { throw FlowError.notAudio }
        let label = [item.artist, item.title].filter { !$0.isEmpty }.joined(separator: " - ")
        var clean = label.components(separatedBy: CharacterSet(charactersIn: "/\\:?%*|\"<>\n")).joined(separator: " ")
        clean = String(clean.drop(while: { $0 == "." || $0 == " " }).prefix(80))
        if clean.isEmpty { clean = "Track" }
        return (file, clean + "." + ext)
    }

    // MARK: Inspecting an unknown API

    static func fetch(_ address: String, headers: String) async throws -> (Data, URLResponse) {
        let (bytes, response) = try await URLSession.shared.data(for: request(address, headers: headers))
        try check(response)
        return (bytes, response)
    }

    // The longest array of objects in the response, which is almost always the result list.
    static func findList(_ object: Any, _ path: String = "", depth: Int = 0) -> (path: String, items: [Any])? {
        if let array = object as? [Any] { return array.first is [String: Any] ? (path, array) : nil }
        guard depth < 5, let dictionary = object as? [String: Any] else { return nil }
        return dictionary.keys.sorted().compactMap { key in
            findList(dictionary[key]!, path.isEmpty ? key : path + "." + key, depth: depth + 1)
        }.max { $0.items.count < $1.items.count }
    }

    // Every text or number field of one result, as dotted paths with their value.
    static func fields(_ object: Any, _ path: String = "", depth: Int = 0) -> [(path: String, value: String)] {
        if let dictionary = object as? [String: Any] {
            guard depth < 4 else { return [] }
            return dictionary.keys.sorted().flatMap { key in
                fields(dictionary[key]!, path.isEmpty ? key : path + "." + key, depth: depth + 1)
            }
        }
        if let array = object as? [Any] {
            return array.first.map { fields($0, path + ".0", depth: depth + 1) } ?? []
        }
        if object is NSNull || path.isEmpty { return [] }
        return [(path, "\(object)")]
    }

    static func guess(_ node: inout FlowNode, from entry: Any) {
        let all = fields(entry)
        func match(_ names: [String]) -> String {
            for name in names {
                if let found = all.first(where: { ($0.path.split(separator: ".").last.map(String.init) ?? "").lowercased() == name }) {
                    return found.path
                }
            }
            return ""
        }
        if node.kind == .files {
            node.namePath = match(["name", "filename", "file", "path"])
            return
        }
        node.idPath = match(["id", "identifier", "trackid", "uuid", "key"])
        node.titlePath = match(["title", "trackname", "name", "track"])
        node.artistPath = match(["artist", "artistname", "artist_name", "creator", "author", "uploader", "user"])
        node.audioPath = all.first { field in
            let value = field.value.lowercased()
            guard value.hasPrefix("http") else { return false }
            let last = field.path.lowercased()
            return audioTypes.contains((URL(string: value)?.pathExtension ?? "")) || last.contains("preview")
                || last.contains("audio") || last.contains("stream")
        }?.path ?? ""
    }
}

struct SendRoute {
    var source = NodeKind.youtube
    var query = "{artist} {title}"
    var message = "{artist} - {title}\n{link}"
    var chat: TelegramChat? = nil

    static func fill(_ template: String, _ song: SongRef, link: String = "") -> String {
        var result = template
        if song.artist.isEmpty {
            result = result.replacingOccurrences(of: "{artist} - ", with: "")
        }
        return result.replacingOccurrences(of: "{artist}", with: song.artist)
            .replacingOccurrences(of: "{title}", with: song.title)
            .replacingOccurrences(of: "{link}", with: link)
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

@MainActor
final class FlowStore: ObservableObject {
    @Published var nodes: [FlowNode] = [] { didSet { save() } }

    private let file = GuardedJSONFile<[FlowNode]>(
        url: FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("nodes.json"))
    @Published private(set) var problem = false      // nodes.json exists but cannot be read

    init() {
        load()
        // Nothing is added or saved over a canvas that could not be read.
        guard !problem else { return }
        prepare()
    }

    private func prepare() {
        // The send nodes appear on the canvas once; deleting them is respected afterwards.
        let added = UserDefaults.standard.bool(forKey: "sendFlowAdded")
        if !added {
            if !nodes.contains(where: { $0.kind == .telegram }) { addSendFlow() }
        } else if !UserDefaults.standard.bool(forKey: "sourceNodesAdded") {
            addMissingSources()
        }
        UserDefaults.standard.set(true, forKey: "sendFlowAdded")
        UserDefaults.standard.set(true, forKey: "sourceNodesAdded")
    }

    // For canvases made before Spotify and Deezer existed: put them beside YouTube Music.
    private func addMissingSources() {
        guard let first = nodes.first(where: { $0.kind == .youtube }) else { return }
        for (column, kind) in [NodeKind.spotify, .deezer].enumerated() where !nodes.contains(where: { $0.kind == kind }) {
            var node = FlowNode(kind: kind, name: kind.title, x: first.x + Double(column + 1) * 220, y: first.y)
            node.next = first.next
            nodes.append(node)
        }
    }

    private func load() {
        let saved: [FlowNode]
        switch file.load() {
        case .missing:
            problem = false
            return
        case .failed:
            problem = true
            return
        case .value(let found):
            problem = false
            saved = found
        }
        // The first test build shipped an Internet Archive preset; remove it with its download node.
        let old = saved.filter { $0.url.contains("archive.org/advancedsearch") || $0.url.contains("archive.org/metadata") }
        let removed = Set(old.map(\.id)).union(saved.filter { $0.kind == .download && $0.folder == "Internet Archive" }.map(\.id))
        var kept = saved.filter { !removed.contains($0.id) }
        for i in kept.indices where removed.contains(kept[i].next ?? UUID()) { kept[i].next = nil }
        nodes = kept
    }

    func retry() {
        load()
        if !problem { prepare() }
    }

    func startFresh() {
        guard (try? file.startFresh()) != nil else { return }
        problem = false
        nodes = []
        addSendFlow()
    }

    func restoreLastGood() {
        guard let saved = try? file.restoreLastGood() else { return }
        problem = false
        nodes = saved
    }

    var unreadableBytes: Data? { file.rawBytes() }
    var hasLastGood: Bool { file.hasLastGood }

    func addSendFlow() {
        guard !problem else { return }
        let row = nodes.isEmpty ? 20 : freeRow
        let chat = FlowNode(kind: .telegram, name: "Telegram", x: 240, y: row + 280)
        let matchers = NodeKind.sources.enumerated().map { column, kind -> FlowNode in
            var node = FlowNode(kind: kind, name: kind.title, x: 20 + Double(column) * 220, y: row + 140)
            node.next = chat.id
            return node
        }
        var song = FlowNode(kind: .song, name: tr("Canción"), x: 240, y: row)
        song.next = matchers.first?.id
        nodes += [song] + matchers + [chat]
    }

    // What "Send to…" should do: the given source node, or the one Song is connected to.
    func route(from id: UUID? = nil) -> SendRoute {
        func chat(after node: FlowNode) -> FlowNode? {
            nodes.first { $0.id == node.next && $0.kind == .telegram }
        }
        let matchers = nodes.filter(\.kind.isSource)
        let wired = nodes.filter { $0.kind == .song }.compactMap { song in matchers.first { $0.id == song.next } }.first
        let match = matchers.first { $0.id == id }
            ?? wired
            ?? matchers.first { chat(after: $0)?.chatId.isEmpty == false }
            ?? matchers.first { chat(after: $0) != nil }
        var route = SendRoute()
        guard let match else { return route }
        route.source = match.kind
        route.query = match.query
        if let target = chat(after: match) {
            route.message = target.message
            if let number = Int64(target.chatId) { route.chat = TelegramChat(id: number, title: target.chatName) }
        }
        return route
    }

    private func save() {
        try? file.save(nodes)        // refused while the file on disk is unread
    }

    // Left edge of the free area under everything already on the canvas.
    var freeRow: Double { (nodes.map(\.y).max() ?? -110) + 130 }

    @discardableResult
    func add(_ kind: NodeKind, at point: CGPoint? = nil) -> UUID {
        let node = FlowNode(kind: kind, name: kind.title, x: Double(point?.x ?? 20), y: point.map { Double($0.y) } ?? freeRow)
        nodes.append(node)
        return node.id
    }

    func connect(_ from: UUID, to: UUID?) {
        guard let i = nodes.firstIndex(where: { $0.id == from }) else { return }
        nodes[i].next = to
    }

    func move(_ id: UUID, to point: CGPoint) {
        guard let i = nodes.firstIndex(where: { $0.id == id }) else { return }
        var moved = nodes[i]
        moved.x = Double(point.x)
        moved.y = Double(point.y)
        nodes[i] = moved
    }

    func update(_ node: FlowNode) {
        if let i = nodes.firstIndex(where: { $0.id == node.id }) { nodes[i] = node }
    }

    func remove(_ id: UUID) {
        var list = nodes.filter { $0.id != id }
        for i in list.indices where list[i].next == id { list[i].next = nil }
        nodes = list
    }

    func addPreviews() {
        guard !problem else { return }
        let row = nodes.isEmpty ? 20 : freeRow
        var save = FlowNode(kind: .download, name: tr("Descarga"), x: 20, y: row + 140)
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

    // Adds a setup shared as JSON. Ids are renewed so importing twice does not clash.
    func importSetup(_ bytes: Data) -> Bool {
        guard !problem, let incoming = try? JSONDecoder().decode([FlowNode].self, from: bytes), !incoming.isEmpty else { return false }
        var ids: [UUID: UUID] = [:]
        for node in incoming { ids[node.id] = UUID() }
        let row = nodes.isEmpty ? 20 : freeRow
        let top = incoming.map(\.y).min() ?? 0
        nodes += incoming.map { node in
            var copy = node
            copy.id = ids[node.id] ?? UUID()
            copy.next = node.next.flatMap { ids[$0] }
            copy.y = node.y - top + row
            return copy
        }
        return true
    }

    // Headers usually hold API keys, so they are left out of what gets shared.
    var exportText: String {
        let clean = nodes.map { node -> FlowNode in
            var copy = node
            copy.headers = ""
            copy.url = Redaction.address(copy.url)
            copy.audioURL = Redaction.address(copy.audioURL)
            copy.chatId = ""
            copy.chatName = ""
            return copy
        }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        return (try? encoder.encode(clean)).flatMap { String(data: $0, encoding: .utf8) } ?? "[]"
    }

    // Takes any link: an audio file, a shared setup, or a JSON API.
    func addLink(_ address: String) async throws -> String {
        guard !problem else { throw FlowError.unreadableNodes }
        let clean = address.trimmingCharacters(in: .whitespacesAndNewlines)
        _ = try FlowRunner.request(clean, headers: "")
        let ext = URL(string: clean)?.pathExtension.lowercased() ?? ""
        let row = nodes.isEmpty ? 20 : freeRow
        let name = URL(string: clean)?.host ?? tr("Enlace")
        if FlowRunner.audioTypes.contains(ext) {
            let save = FlowNode(kind: .download, name: tr("Descarga"), x: 20, y: row + 140)
            var link = FlowNode(kind: .link, name: (URL(string: clean)?.lastPathComponent ?? name), x: 20, y: row)
            link.url = clean
            link.next = save.id
            nodes += [link, save]
            return tr("Enlace de audio añadido")
        }
        let (bytes, response) = try await FlowRunner.fetch(clean.replacingOccurrences(of: "{query}", with: "love"), headers: "")
        if importSetup(bytes) { return tr("Configuración importada") }
        if let json = try? JSONSerialization.jsonObject(with: bytes), let found = FlowRunner.findList(json) {
            var search = FlowNode(kind: .search, name: name, x: 20, y: row)
            search.url = Self.withQuery(clean)
            search.listPath = found.path
            if let first = found.items.first { FlowRunner.guess(&search, from: first) }
            let save = FlowNode(kind: .download, name: tr("Descarga"), x: 20, y: row + 140)
            if !search.audioPath.isEmpty { search.next = save.id }
            nodes += search.audioPath.isEmpty ? [search] : [search, save]
            return tr("API añadida. Revisa los campos detectados.")
        }
        if response.mimeType?.hasPrefix("audio/") == true {
            var link = FlowNode(kind: .link, name: name, x: 20, y: row)
            link.url = clean
            let save = FlowNode(kind: .download, name: tr("Descarga"), x: 20, y: row + 140)
            link.next = save.id
            nodes += [link, save]
            return tr("Enlace de audio añadido")
        }
        throw FlowError.unknownLink
    }

    // Turns the search words already in a URL into the {query} placeholder.
    static func withQuery(_ address: String) -> String {
        guard !address.contains("{query}") else { return address }
        let pattern = "([?&](q|query|term|search|s|keyword)=)[^&]*"
        return address.replacingOccurrences(of: pattern, with: "$1{query}", options: [.regularExpression, .caseInsensitive])
    }
}

