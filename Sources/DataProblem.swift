import SwiftUI

// Shown when a saved file exists but cannot be read. Nothing is written until the user chooses.
struct DataProblemCard: View {
    let title: String
    let fileName: String
    let bytes: Data?
    let hasLastGood: Bool
    let retry: @MainActor () -> Void
    let restore: @MainActor () -> Void
    let startFresh: @MainActor () -> Void
    @State private var exporting = false
    @State private var confirming = false

    var body: some View {
        Card {
            VStack(alignment: .leading, spacing: 10) {
                Text(title).font(.inter(17, .bold))
                Text(tr("El archivo sigue en el teléfono y no se ha modificado."))
                    .font(.inter(12, .medium)).foregroundStyle(Theme.dim)
                HStack {
                    Button(tr("Reintentar")) { retry() }.buttonStyle(PillStyle())
                    if bytes != nil {
                        Button(tr("Exportar archivo")) { exporting = true }.buttonStyle(PillStyle(filled: false))
                    }
                }
                if hasLastGood {
                    Button(tr("Usar la última copia buena")) { restore() }.buttonStyle(PillStyle(filled: false))
                }
                Button(tr("Empezar de cero")) { confirming = true }
                    .font(.inter(13, .semibold)).buttonStyle(TextPressStyle())
            }
        }
        .fileExporter(isPresented: $exporting, document: bytes.map { BackupFile(bytes: $0) },
                      contentType: .json, defaultFilename: fileName) { _ in }
        .confirmationDialog(tr("¿Empezar de cero?"), isPresented: $confirming, titleVisibility: .visible) {
            Button(tr("Empezar de cero"), role: .destructive) { startFresh() }
        } message: {
            Text(tr("El archivo anterior se guarda aparte."))
        }
    }
}
