import RhythMuseCore
import SwiftUI
import UIKit

// Descarga las letras que faltan, una por una y con pausas para no saturar LRCLIB.
@MainActor
final class LyricsBatch: ObservableObject {
    @Published private(set) var running = false
    @Published private(set) var done = 0
    @Published private(set) var total = 0
    @Published private(set) var found = 0
    @Published private(set) var message = ""
    private var task: Task<Void, Never>? = nil

    func start(_ library: Library) {
        guard !running else { return }
        running = true
        done = 0
        total = 0
        found = 0
        message = ""
        UIApplication.shared.isIdleTimerDisabled = true
        task = Task {
            await run(library)
            if Task.isCancelled { message = tr("Descarga cancelada") }
            running = false
            UIApplication.shared.isIdleTimerDisabled = false
        }
    }

    func cancel() { task?.cancel() }

    private func run(_ library: Library) async {
        var pending: [Track] = []
        for track in library.tracks {
            if Task.isCancelled { return }
            let lines = await Lyrics.load(audio: library.url(for: track), lrc: library.lyricsURL(for: track))
            if lines.isEmpty { pending.append(track) }
        }
        total = pending.count
        var errors = 0
        var saveErrors = 0
        for track in pending {
            if Task.isCancelled { break }
            do {
                if let text = try await LRCLib.fetch(title: track.title, artist: track.artist, duration: track.duration) {
                    if library.saveLyrics(text, for: track) { found += 1 }
                    else { saveErrors += 1 }
                }
                errors = 0
            } catch {
                errors += 1
                if errors >= 5 {
                    message = tr("Se detuvo: no hay conexión con LRCLIB")
                    return
                }
            }
            done += 1
            try? await Task.sleep(nanoseconds: 500_000_000)
        }
        if Task.isCancelled {
            message = tr("Descarga cancelada")
        } else if saveErrors > 0 {
            message = trf("Letras nuevas: %d de %d. No se pudieron guardar: %d", found, total, saveErrors)
        } else {
            message = total == 0 ? tr("No faltan letras") : trf("Letras nuevas: %d de %d", found, total)
        }
    }
}

struct LyricsBatchCard: View {
    @EnvironmentObject var library: Library
    @EnvironmentObject var batch: LyricsBatch

    var body: some View {
        Card {
            VStack(alignment: .leading, spacing: 12) {
                Text(tr("Letras")).font(.inter(20, .bold))
                Text(tr("Busca en LRCLIB las letras que faltan. Deja la app abierta mientras descarga."))
                    .font(.inter(12, .medium))
                    .foregroundStyle(Theme.dim)
                if batch.running {
                    ProgressView(value: Double(batch.done), total: Double(max(batch.total, 1)))
                    Text("\(batch.done) / \(batch.total)").font(.inter(12, .semibold).monospacedDigit())
                    Button(tr("Cancelar")) { batch.cancel() }.buttonStyle(PillStyle(filled: false))
                } else {
                    Button(tr("Descargar todas las letras")) { batch.start(library) }.buttonStyle(PillStyle())
                }
                if !batch.message.isEmpty {
                    Text(batch.message).font(.inter(12, .semibold)).foregroundStyle(.tint)
                }
            }
        }
    }
}
