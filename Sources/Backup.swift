import RhythMuseCore
import SwiftUI
import UniformTypeIdentifiers

struct Backup: Codable {
    static let currentVersion = 1
    var version = Backup.currentVersion
    var data: UserData
    var covers: [String: Data] = [:]
    var lyrics: [String: String] = [:]
}

struct BackupFile: FileDocument {
    static var readableContentTypes: [UTType] { [.json] }
    var bytes: Data

    init(bytes: Data) { self.bytes = bytes }

    init(configuration: ReadConfiguration) throws {
        bytes = configuration.file.regularFileContents ?? Data()
    }

    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        FileWrapper(regularFileWithContents: bytes)
    }
}

struct BackupCard: View {
    @EnvironmentObject var library: Library
    @State var file: BackupFile? = nil
    @State var exporting = false
    @State var restoring = false
    @State var message = ""

    var body: some View {
        Card {
            VStack(alignment: .leading, spacing: 12) {
                Text(tr("Respaldo")).font(.inter(20, .bold))
                Text(tr("Favoritos, listas, historial, datos editados, portadas y letras. No incluye la música."))
                    .font(.inter(12, .medium))
                    .foregroundStyle(Theme.dim)
                HStack {
                    Button(tr("Guardar respaldo")) {
                        if let bytes = library.makeBackup() {
                            file = BackupFile(bytes: bytes)
                            exporting = true
                        }
                    }
                    .buttonStyle(PillStyle())
                    .fileExporter(isPresented: $exporting, document: file, contentType: .json,
                                  defaultFilename: "RhythMuse-respaldo") { result in
                        if case .success = result { message = tr("Respaldo guardado") }
                    }
                    Button(tr("Restaurar")) { restoring = true }
                        .buttonStyle(PillStyle(filled: false))
                        .fileImporter(isPresented: $restoring, allowedContentTypes: [.json]) { result in
                            if case .success(let url) = result { restore(url) }
                        }
                }
                if !message.isEmpty {
                    Text(message).font(.inter(12, .semibold)).foregroundStyle(.tint)
                }
            }
        }
    }

    private func restore(_ url: URL) {
        guard !library.dataProblem else {
            message = tr("No se guardó: tus datos no se pudieron leer")
            return
        }
        let access = url.startAccessingSecurityScopedResource()
        defer { if access { url.stopAccessingSecurityScopedResource() } }
        if let bytes = try? Data(contentsOf: url), library.restore(bytes) {
            message = tr("Respaldo restaurado")
        } else {
            message = tr("El archivo no es un respaldo válido")
        }
    }
}
