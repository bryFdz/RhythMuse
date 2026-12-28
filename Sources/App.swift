// RhythMuse — GPL-3.0. Diseño basado en Mochy Music (github.com/realidkroo/Mochy-Music).
import SwiftUI

@main
struct RhythMuseApp: App {
    @StateObject private var library: Library
    @StateObject private var player: Player
    @StateObject private var ui = UIState()
    @StateObject private var batch = LyricsBatch()
    @AppStorage("lang") private var lang = ""

    init() {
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
        }
    }
}
