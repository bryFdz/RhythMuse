import RhythMuseLibrary
import SwiftUI

struct Card<Content: View>: View {
    @ViewBuilder var content: Content

    var body: some View {
        content
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Theme.card, in: RoundedRectangle(cornerRadius: 24, style: .continuous))
    }
}

struct SubScreen<Content: View>: View {
    let title: String
    @ViewBuilder var content: Content

    var body: some View {
        ScrollView(showsIndicators: false) {
            VStack(spacing: 14) {
                BackButton().frame(maxWidth: .infinity, alignment: .leading)
                ScreenTitle(text: title).padding(.top, 20).padding(.bottom, 10)
                content
            }
            .padding(.horizontal, 20)
            .padding(.bottom, 170)
        }
        .background(Theme.background)
    }
}

struct SettingsView: View {
    @EnvironmentObject var library: Library
    @EnvironmentObject var ui: UIState

    var body: some View {
        ScrollView(showsIndicators: false) {
            VStack(spacing: 14) {
                ScreenTitle(text: tr("Ajustes"))
                link(.audioLab, "Audio Lab", tr("Ecualizador, efectos, fundido y temporizador"), "slider.vertical.3")
                link(.customize, tr("Personalizar"), tr("Estilo del reproductor, color y portadas"), "paintbrush.fill")
                link(.storage, tr("Almacenamiento"), tr("Cuánto ocupa tu música"), "internaldrive.fill")
                link(.nodes, tr("Nodos"), tr("Conecta APIs y descarga música (experimental)"), "point.3.connected.trianglepath.dotted")
                link(.sharing, tr("Enviar a…"), tr("Claves de música y cuenta de Telegram"), "paperplane.fill")
                LyricsBatchCard()
                BackupCard()
                Card {
                    VStack(alignment: .leading, spacing: 14) {
                        Button { ui.importing = true } label: { Label(tr("Importar música"), systemImage: "plus") }
                        Button { Task { await library.scan(force: true) } } label: {
                            Label(tr("Volver a leer etiquetas"), systemImage: "arrow.clockwise")
                        }
                        .disabled(library.scanning)
                    }
                    .font(.inter(15, .semibold))
                }
                Card {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("RhythMuse 2.3 test").font(.inter(15, .bold))
                        Text(tr("Software libre bajo GPL-3.0. Diseño basado en Mochy Music, de realidkroo y colaboradores. Fuente Inter (SIL OFL 1.1). Letras de lrclib.net y portadas de MusicBrainz y Cover Art Archive."))
                            .font(.inter(12))
                            .foregroundStyle(Theme.dim)
                    }
                }
            }
            .padding(.horizontal, 20)
            .padding(.top, 8)
            .padding(.bottom, 170)
        }
        .background(Theme.background)
    }

    private func link(_ route: Route, _ title: String, _ subtitle: String, _ icon: String) -> some View {
        NavigationLink(value: route) {
            Card {
                HStack(spacing: 14) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(title).font(.inter(20, .bold))
                        Text(subtitle).font(.inter(12, .medium)).foregroundStyle(Theme.dim)
                    }
                    Spacer()
                    Image(systemName: icon).font(.system(size: 28, weight: .semibold)).foregroundStyle(.tint)
                }
                .foregroundStyle(.white)
            }
        }
        .buttonStyle(PressStyle())
    }
}

struct AudioLabView: View {
    @EnvironmentObject var player: Player

    var body: some View {
        SubScreen(title: "Audio\nLab") {
            NavigationLink(value: Route.equalizer) {
                Card {
                    VStack(alignment: .leading, spacing: 30) {
                        HStack {
                            Spacer()
                            Image(systemName: "slider.vertical.3").font(.system(size: 48, weight: .semibold))
                        }
                        Text(tr("Ecualizador")).font(.inter(24, .bold))
                    }
                    .foregroundStyle(.white)
                }
            }
            .buttonStyle(PressStyle())
            Card { effects }
            Card { transition }
            Card { sleep }
        }
    }

    private var effects: some View {
        VStack(spacing: 14) {
            Text(tr("Efectos de audio")).font(.inter(20, .bold)).frame(maxWidth: .infinity, alignment: .leading)
            LabeledSlider(title: tr("Refuerzo de graves"), value: "\(Int(player.bass)) dB",
                          binding: Binding(get: { player.bass }, set: { player.setBass($0) }), range: 0...12, step: 1)
            LabeledSlider(title: tr("Sonido envolvente"), value: "\(Int(player.space)) %",
                          binding: Binding(get: { player.space }, set: { player.setSpace($0) }), range: 0...60, step: 5)
            LabeledSlider(title: tr("Velocidad"), value: String(format: "%.2f×", player.rate),
                          binding: Binding(get: { player.rate }, set: { player.setRate($0) }), range: 0.5...1.5, step: 0.05)
            LabeledSlider(title: tr("Tono"), value: trf("%d semitonos", Int(player.pitch)),
                          binding: Binding(get: { player.pitch }, set: { player.setPitch($0) }), range: -6...6, step: 1)
            Button(tr("Restablecer")) {
                player.setBass(0)
                player.setSpace(0)
                player.setRate(1)
                player.setPitch(0)
            }
            .buttonStyle(PillStyle(filled: false))
        }
    }

    private var transition: some View {
        VStack(spacing: 12) {
            HStack {
                Text(tr("Transición")).font(.inter(20, .bold))
                Spacer()
                Image(systemName: "point.topleft.down.curvedto.point.bottomright.up").foregroundStyle(.tint)
            }
            LabeledSlider(title: tr("Fundido cruzado"),
                          value: player.crossfade == 0 ? tr("No") : "\(Int(player.crossfade)) s",
                          binding: Binding(get: { player.crossfade }, set: { player.setCrossfade($0) }),
                          range: 0...12, step: 1)
        }
    }

    private var sleep: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(tr("Temporizador")).font(.inter(20, .bold))
            HStack(spacing: 8) {
                ForEach([15, 30, 60], id: \.self) { minutes in
                    Chip(title: "\(minutes) min", selected: false) { player.setSleepTimer(minutes: minutes) }
                }
                Chip(title: tr("No"), selected: player.sleepUntil == nil && !player.sleepAtTrackEnd) {
                    player.setSleepTimer(minutes: 0)
                }
            }
            Chip(title: tr("Al terminar la canción"), selected: player.sleepAtTrackEnd) { player.sleepAfterTrack() }
            if let end = player.sleepUntil {
                Text(trf("Se pausará a las %@", end.formatted(date: .omitted, time: .shortened)))
                    .font(.inter(12)).foregroundStyle(Theme.dim)
            }
        }
    }
}

struct EqualizerView: View {
    @EnvironmentObject var player: Player

    private let presets: [(String, [Float])] = [
        ("Plano", [0, 0, 0, 0, 0, 0, 0, 0, 0, 0]),
        ("Graves", [6, 5, 4, 2, 0, 0, 0, 0, 0, 0]),
        ("Voz", [-2, -1, 0, 1, 3, 4, 4, 2, 0, -1]),
        ("Agudos", [0, 0, 0, 0, 0, 1, 2, 4, 5, 6]),
        ("Rock", [4, 3, 2, 0, -1, -1, 1, 3, 4, 4]),
        ("Pop", [-1, 0, 2, 4, 4, 2, 0, -1, -1, -1])
    ]

    var body: some View {
        SubScreen(title: tr("Ecualizador")) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(presets, id: \.0) { preset in
                        Chip(title: tr(preset.0), selected: player.gains == preset.1) { player.setEqualizer(preset.1) }
                    }
                }
            }
            Card {
                HStack(spacing: 0) {
                    ForEach(Player.frequencies.indices, id: \.self) { i in
                        VStack(spacing: 8) {
                            Text("\(Int(player.gains[i]))").font(.inter(10, .semibold))
                            VerticalBand(value: player.gains[i]) { player.setGain($0, band: i) }
                            Text(label(Player.frequencies[i])).font(.inter(9, .medium)).foregroundStyle(Theme.dim)
                        }
                        .frame(maxWidth: .infinity)
                    }
                }
            }
        }
    }

    private func label(_ f: Float) -> String {
        f >= 1000 ? "\(Int(f / 1000))k" : "\(Int(f))"
    }
}

struct VerticalBand: View {
    let value: Float
    let onChange: (Float) -> Void

    var body: some View {
        GeometryReader { geo in
            let height = geo.size.height
            let y = height * CGFloat(1 - (value + 12) / 24)
            ZStack {
                Capsule().fill(Color.white.opacity(0.15)).frame(width: 5)
                Circle().fill(.tint).frame(width: 18, height: 18)
                    .position(x: geo.size.width / 2, y: y)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0).onChanged { drag in
                let fraction = Float(min(max(drag.location.y / height, 0), 1))
                onChange((12 - fraction * 24).rounded())
            })
        }
        .frame(height: 220)
    }
}

struct CustomizeView: View {
    @AppStorage("accent2") private var accent = 0
    @AppStorage("rounding") private var rounding = 25.0
    @AppStorage("playerStyle") private var style = 0
    @AppStorage("lyricSize") private var lyricSize = 28.0
    @AppStorage("lang") private var lang = ""
    @AppStorage("tilt") private var tilt = true

    var body: some View {
        SubScreen(title: tr("Personalizar")) {
            Card {
                VStack(spacing: 12) {
                    Toggle(isOn: $tilt) { Text(tr("Movimiento al inclinar el teléfono")).font(.inter(14, .semibold)) }
                    if tilt {
                        NavigationLink(value: Route.tilt) {
                            HStack {
                                Label(tr("Ajustar el efecto"), systemImage: "slider.horizontal.3")
                                Spacer()
                                Image(systemName: "chevron.right")
                            }
                            .font(.inter(14, .semibold))
                        }
                    }
                }
            }
            Card {
                VStack(alignment: .leading, spacing: 12) {
                    Text(tr("Idioma")).font(.inter(14, .semibold))
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 8) {
                            ForEach(Language.options, id: \.code) { option in
                                Chip(title: option.code.isEmpty ? tr("Automático") : option.name,
                                     selected: lang == option.code) { lang = option.code }
                            }
                        }
                    }
                }
            }
            Card {
                VStack(alignment: .leading, spacing: 12) {
                    Text(tr("Color")).font(.inter(14, .semibold))
                    HStack {
                        ForEach(Theme.accents.indices, id: \.self) { i in
                            Circle().fill(Theme.accents[i]).frame(width: 34, height: 34)
                                .overlay(Circle().stroke(Color.white, lineWidth: accent == i ? 3 : 0).padding(-4))
                                .frame(maxWidth: .infinity)
                                .onTapGesture { accent = i }
                                .accessibilityLabel(tr(Theme.accentNames[i]))
                        }
                    }
                }
            }
            Card {
                VStack(spacing: 10) {
                    HStack(alignment: .bottom) {
                        VStack(alignment: .leading, spacing: 30) {
                            Text(tr("Redondeo\nde portadas")).font(.inter(14, .semibold))
                            Text("\(Int(rounding))px").font(.inter(28, .bold))
                        }
                        Spacer()
                        RoundedRectangle(cornerRadius: CGFloat(rounding), style: .continuous)
                            .fill(Color(white: 0.85))
                            .frame(width: 110, height: 110)
                    }
                    Slider(value: $rounding, in: 0...50, step: 1)
                }
            }
            Card {
                VStack(alignment: .leading, spacing: 12) {
                    Text(tr("Estilo del reproductor")).font(.inter(14, .semibold))
                    StylePicker(selection: $style)
                }
            }
            Card {
                VStack(alignment: .leading, spacing: 10) {
                    Text(tr("Letra de ejemplo")).font(.inter(CGFloat(lyricSize), .bold))
                    LabeledSlider(title: tr("Tamaño de la letra"), value: "\(Int(lyricSize))",
                                  binding: $lyricSize, range: 20...38, step: 1)
                }
            }
        }
    }
}

struct StorageView: View {
    @EnvironmentObject var library: Library
    @State private var use = StorageUse()

    var body: some View {
        SubScreen(title: tr("Almacenamiento")) {
            Card {
                VStack(alignment: .leading, spacing: 12) {
                    Text(tr("General")).font(.inter(15, .bold))
                    GeometryReader { geo in
                        ZStack(alignment: .leading) {
                            Capsule().fill(Color.white.opacity(0.2))
                            Capsule().fill(.tint).frame(width: max(8, geo.size.width * share))
                        }
                    }
                    .frame(height: 9)
                    Text(trf("%@ libres", bytes(use.free))).font(.inter(12, .medium)).foregroundStyle(Theme.dim)
                }
            }
            Card {
                VStack(spacing: 12) {
                    row(tr("Música"), use.music)
                    row(tr("Letras"), use.lyrics)
                    row(tr("Portadas en caché"), use.covers)
                }
            }
            Button(tr("Regenerar portadas")) {
                Task {
                    await library.rebuildCovers()
                    use = library.storageUse()
                }
            }
            .buttonStyle(PillStyle(filled: false))
            .disabled(library.scanning)
        }
        .onAppear { use = library.storageUse() }
    }

    private var share: CGFloat {
        let used = use.music + use.lyrics + use.covers
        return CGFloat(Double(used) / Double(max(used + use.free, 1)))
    }

    private func bytes(_ value: Int64) -> String {
        ByteCountFormatter.string(fromByteCount: value, countStyle: .file)
    }

    private func row(_ title: String, _ value: Int64) -> some View {
        HStack {
            Text(title).font(.inter(14, .semibold))
            Spacer()
            Text(bytes(value)).font(.inter(13, .medium)).foregroundStyle(Theme.dim)
        }
    }
}
