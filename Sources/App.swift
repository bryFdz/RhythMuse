// RhythMuse — GPL-3.0. Diseño basado en Mochy Music (github.com/realidkroo/Mochy-Music).
import SwiftUI

@main
struct RhythMuseApp: App {
    @StateObject private var library: Library
    @StateObject private var player: Player
    @StateObject private var ui = UIState()
    @StateObject private var batch = LyricsBatch()
    @AppStorage("lang") private var lang = ""
    @Environment(\.scenePhase) private var scenePhase

    init() {
        Keys.vault.migrate(Keys.names)
        let lib = Library()
        _library = StateObject(wrappedValue: lib)
        _player = StateObject(wrappedValue: Player(library: lib))
    }

    var body: some Scene {
        WindowGroup {
            RootView()
                .id(lang)          // redibuja todo al cambiar de idioma
                .environmentObject(batch)
                .environmentObject(library)
                .environmentObject(player)
                .environmentObject(player.clock)
                .environmentObject(ui)
                .preferredColorScheme(.dark)
                .task {
                    await library.scan()
                    player.restoreSession()
                }
                .onChange(of: scenePhase) { phase in
                    // Picks up songs and lyrics copied with the Files app while the app was away.
                    if phase == .active {
                        Keys.vault.refresh()
                        if library.dataProblem { library.retryUserData() }    // the phone may have been locked
                        Task { await library.scan() }
                    }
                }
        }
    }
}
