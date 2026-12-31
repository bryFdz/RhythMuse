import SwiftUI

private struct Field: Identifiable {
    let path: String
    let value: String
    var id: String { path }
}

private struct Role: Identifiable {
    let name: String
    let key: WritableKeyPath<FlowNode, String>
    var id: String { name }
}

struct NodeEditor: View {
    @ObservedObject var store: FlowStore
    @State var node: FlowNode
    @Environment(\.dismiss) private var dismiss
    @State private var sample = "love"
    @State private var busy = false
    @State private var failure = ""
    @State private var raw = ""
    @State private var found: [Field] = []
    @State private var listPath = ""
    @State private var count = 0
    @State private var first: Any? = nil
    @State private var choosingChat = false

    private var draft: [FlowNode] { store.nodes.map { $0.id == node.id ? node : $0 } }
    private var targets: [FlowNode] { store.nodes.filter { $0.id != node.id && node.accepts($0.kind) } }

    var body: some View {
        NavigationStack {
            Form {
                TextField(tr("Nombre"), text: $node.name)
                let problems = node.problems(in: draft)
                if !problems.isEmpty {
                    Section {
                        ForEach(problems, id: \.self) { problem in
                            Label(problem, systemImage: "exclamationmark.triangle.fill").font(.footnote).foregroundStyle(.yellow)
                        }
                    }
                }
                fields
                if node.kind == .search || node.kind == .files { test }
                Section {
                    if node.hasOutput {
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
            }
            .navigationTitle(node.kind.title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button(tr("Cancelar")) { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button(tr("Guardar")) {
                        store.update(node)
                        dismiss()
                    }
                }
            }
        }
    }

    @ViewBuilder private var fields: some View {
        switch node.kind {
        case .search:
            field(tr("Dirección de la API (usa {query})"), $node.url)
            field(tr("Cabeceras (Nombre: valor)"), $node.headers)
            field(tr("Ruta de la lista"), $node.listPath)
            field(tr("Ruta del identificador"), $node.idPath)
            field(tr("Ruta del título"), $node.titlePath)
            field(tr("Ruta del artista"), $node.artistPath)
            field(tr("Ruta del audio (si la hay)"), $node.audioPath)
        case .files:
            field(tr("Dirección de la API (usa {id})"), $node.url)
            field(tr("Cabeceras (Nombre: valor)"), $node.headers)
            field(tr("Ruta de la lista"), $node.listPath)
            field(tr("Ruta del nombre de archivo"), $node.namePath)
            field(tr("Dirección del audio (usa {id} y {name})"), $node.audioURL)
            field(tr("Extensiones"), $node.extensions)
        case .link:
            field(tr("Enlace directo al audio"), $node.url)
            field(tr("Cabeceras (Nombre: valor)"), $node.headers)
        case .download:
            field(tr("Carpeta dentro de Music"), $node.folder)
        case .song:
            Text(tr("Es la canción que eliges en Explorar o en los charts. Pulsa ▶ en el lienzo para probar con otra."))
                .font(.footnote).foregroundStyle(.secondary)
        case .youtube, .spotify:
            field(tr("Qué buscar (usa {artist} y {title})"), $node.query)
            keysLink
        case .deezer:
            field(tr("Qué buscar (usa {artist} y {title})"), $node.query)
        case .telegram:
            Section {
                LabeledContent("Chat", value: node.chatId.isEmpty ? tr("Preguntar al enviar") : node.chatName)
                Button(tr("Elegir chat")) { choosingChat = true }
                    .sheet(isPresented: $choosingChat) {
                        ChooseChatView { chat in
                            node.chatId = String(chat.id)
                            node.chatName = chat.title
                        }
                    }
                if !node.chatId.isEmpty {
                    Button(tr("Preguntar al enviar")) {
                        node.chatId = ""
                        node.chatName = ""
                    }
                }
            }
            field(tr("Mensaje (usa {artist}, {title} y {link})"), $node.message)
            keysLink
        }
    }

    private var keysLink: some View {
        NavigationLink(tr("Claves y cuenta")) {
            ScrollView { ShareSetup().padding(20) }
                .background(Theme.background)
                .foregroundStyle(.white)
        }
    }

    // MARK: Test

    private var test: some View {
        Section(tr("Probar")) {
            HStack {
                TextField(node.kind == .search ? tr("Texto de búsqueda") : tr("Identificador"), text: $sample)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                Button(tr("Probar")) { run() }
                    .buttonStyle(.borderless)
                    .disabled(busy || sample.isEmpty)
            }
            if busy { ProgressView() }
            if !failure.isEmpty { Text(failure).font(.footnote).foregroundStyle(.red) }
            if first != nil {
                Text(trf("%d resultados en «%@»", count, listPath)).font(.footnote)
                Button(tr("Rellenar rutas automáticamente")) {
                    node.listPath = listPath
                    if let first { FlowRunner.guess(&node, from: first) }
                }
                DisclosureGroup(tr("Campos del primer resultado")) {
                    ForEach(found) { entry in
                        Menu {
                            ForEach(roles) { role in
                                Button(role.name) { node[keyPath: role.key] = entry.path }
                            }
                        } label: {
                            VStack(alignment: .leading) {
                                Text(entry.path).font(.caption.monospaced())
                                Text(entry.value).font(.caption2).foregroundStyle(.secondary).lineLimit(1)
                            }
                        }
                    }
                }
            }
            if !raw.isEmpty {
                DisclosureGroup(tr("Respuesta sin procesar")) {
                    Text(raw).font(.caption2.monospaced()).textSelection(.enabled)
                }
            }
        }
    }

    private var roles: [Role] {
        if node.kind == .files { return [Role(name: tr("Ruta del nombre de archivo"), key: \.namePath)] }
        return [Role(name: tr("Ruta del identificador"), key: \.idPath), Role(name: tr("Ruta del título"), key: \.titlePath),
                Role(name: tr("Ruta del artista"), key: \.artistPath), Role(name: tr("Ruta del audio (si la hay)"), key: \.audioPath)]
    }

    private func run() {
        busy = true
        failure = ""
        raw = ""
        first = nil
        found = []
        let address = FlowRunner.fill(node.url, ["query": sample, "id": sample])
        let headers = node.headers
        let wanted = node.listPath
        Task { @MainActor in
            defer { busy = false }
            do {
                let (bytes, _) = try await FlowRunner.fetch(address, headers: headers)
                raw = String(decoding: bytes.prefix(6000), as: UTF8.self)
                let json = try JSONSerialization.jsonObject(with: bytes)
                var list = wanted.isEmpty ? json as? [Any] : FlowRunner.value(json, wanted) as? [Any]
                listPath = wanted
                if list?.first == nil, let guess = FlowRunner.findList(json) {
                    list = guess.items
                    listPath = guess.path
                }
                guard let list, let entry = list.first else { throw FlowError.noList(wanted) }
                count = list.count
                first = entry
                found = FlowRunner.fields(entry).map { Field(path: $0.path, value: $0.value) }
            } catch {
                failure = error.localizedDescription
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
