import AVKit
import MediaPlayer
import SwiftUI

enum PlayerStyle: Int, CaseIterable {
    case flagship, classic, turntable, poster, lyrics

    var name: String {
        switch self {
        case .flagship: return "Flagship"
        case .classic: return "Clásico"
        case .turntable: return "Tocadiscos"
        case .poster: return "Póster"
        case .lyrics: return "Letra"
        }
    }

    var icon: String {
        switch self {
        case .flagship: return "iphone"
        case .classic: return "square"
        case .turntable: return "opticaldisc"
        case .poster: return "textformat.size.larger"
        case .lyrics: return "text.quote"
        }
    }
}

enum PlayerPage {
    case main, lyrics, queue
}

struct StylePicker: View {
    @Binding var selection: Int

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 10) {
                ForEach(PlayerStyle.allCases, id: \.self) { style in
                    Button { selection = style.rawValue } label: {
                        VStack(spacing: 10) {
                            Image(systemName: style.icon).font(.system(size: 28, weight: .semibold))
                            Text(tr(style.name)).font(.inter(12, .semibold))
                        }
                        .foregroundStyle(.white)
                        .frame(width: 92, height: 120)
                        .background(Theme.chip, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous)
                            .stroke(Color.white, lineWidth: selection == style.rawValue ? 2 : 0))
                    }
                    .buttonStyle(PressStyle())
                }
            }
            .padding(2)
        }
    }
}

struct NowPlayingView: View {
    @EnvironmentObject var library: Library
    @EnvironmentObject var player: Player
    @EnvironmentObject var ui: UIState
    @AppStorage("playerStyle") private var styleIndex = 0
    @State private var page = PlayerPage.main
    @State private var lyrics: [LyricLine] = []
    @State private var dragDown: CGFloat = 0
    @State private var choosingStyle = false
    @State private var lyricsTrack = ""

    private var style: PlayerStyle { PlayerStyle(rawValue: styleIndex) ?? .flagship }

    var body: some View {
        if let track = player.current {
            VStack(spacing: 0) {
                handle.tilt(.controls, tiltGroup)
                switch page {
                case .main: mainPage(track)
                case .lyrics: lyricsPage(track)
                case .queue: queuePage(track)
                }
            }
            .id(tiltGroup)      // the tilt values are bound per group
            .padding(.horizontal, 28)
            .padding(.bottom, 8)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .foregroundStyle(.white)
            .background { backdrop(track) }
            .offset(y: dragDown)
            .onAppear { dragDown = 0 }
            .task(id: "\(track.id)#\(library.revision)") {
                if lyricsTrack != track.id {
                    lyrics = []
                    lyricsTrack = track.id
                }
                lyrics = await Lyrics.load(audio: library.url(for: track), lrc: library.lyricsURL(for: track))
            }
            .sheet(isPresented: $choosingStyle) {
                VStack(spacing: 16) {
                    Text(tr("Estilos")).font(.inter(20, .bold))
                    StylePicker(selection: $styleIndex)
                    Button(tr("Listo")) { choosingStyle = false }.buttonStyle(PillStyle())
                }
                .padding(20)
                .presentationDetents([.height(280)])
            }
        }
    }

    // MARK: Profundidad

    // Which set of parallax values applies. nil keeps everything still.
    private var tiltGroup: TiltGroup? {
        guard page == .main else { return nil }
        switch style {
        case .flagship, .poster: return .full
        case .classic, .turntable: return .square
        case .lyrics: return nil
        }
    }

    // MARK: Fondo

    private func backdrop(_ track: Track) -> some View {
        let palette = library.palette(for: track.id)
        return ZStack(alignment: .top) {
            Color.black
            ZStack {
                CoverImage(id: track.id, iconSize: 100)
                    .blur(radius: 60, opaque: true)
                    .overlay(Color.black.opacity(0.45))
                LinearGradient(colors: [.clear, palette.dark.opacity(0.8)], startPoint: .center, endPoint: .bottom)
            }
            .tilt(.background, tiltGroup)
            .id(tiltGroup)
            if tiltGroup == .full {
                fullCover(track).tilt(.cover, tiltGroup)
            }
        }
        .ignoresSafeArea()
    }

    private func fullCover(_ track: Track) -> some View {
        GeometryReader { geo in
            CoverImage(id: track.id, iconSize: 100)
                .frame(height: geo.size.height * (style == .poster ? 0.78 : 0.62))
                .overlay(Glint(active: true))
                .mask {
                    LinearGradient(stops: [.init(color: .black, location: 0.65), .init(color: .clear, location: 1)],
                                   startPoint: .top, endPoint: .bottom)
                }
        }
    }

    // MARK: Gestos

    private var handle: some View {
        Capsule()
            .fill(Color.white.opacity(0.5))
            .frame(width: 40, height: 5)
            .padding(.vertical, 12)
            .frame(maxWidth: .infinity)
            .contentShape(Rectangle())
            .onTapGesture { ui.showPlayer = false }
            .gesture(artGesture)
    }

    // Deslizar abajo cierra; a los lados cambia de canción.
    private var artGesture: some Gesture {
        DragGesture(minimumDistance: 20, coordinateSpace: .global)
            .onChanged { value in
                if value.translation.height > abs(value.translation.width) {
                    dragDown = max(0, value.translation.height)
                }
            }
            .onEnded { value in
                let w = value.translation.width
                let h = value.translation.height
                if h > 120 && h > abs(w) {
                    ui.showPlayer = false
                    return      // keep the drag offset, so it does not bounce up while leaving
                } else if abs(w) > 70 && abs(w) > abs(h) {
                    if w < 0 { player.next() } else { player.previous() }
                }
                withAnimation(.spring()) { dragDown = 0 }
            }
    }

    private func gestureArea<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        content()
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .contentShape(Rectangle())
            .onLongPressGesture { choosingStyle = true }
            .gesture(artGesture)
    }

    // MARK: Página principal

    private func mainPage(_ track: Track) -> some View {
        VStack(spacing: 14) {
            gestureArea {
                hero(track)
                    .id(track.id)
                    .transition(.opacity.combined(with: .scale(scale: 0.92)))
            }
            .animation(.spring(response: 0.45, dampingFraction: 0.85), value: track.id)
            // The poster title is text, so it moves with the controls.
            .tilt(style == .poster ? .controls : .cover, tiltGroup)
            VStack(spacing: 14) {
            if style == .classic || style == .turntable {
                songInfo(track)
                currentLine
            } else {
                songInfo(track)
            }
            SeekBar()
            transport
            volume
            bottomRow
            if style == .flagship { lyricPeek }
            }
            .tilt(.controls, tiltGroup)
        }
    }

    @ViewBuilder private func hero(_ track: Track) -> some View {
        switch style {
        case .flagship:
            Color.clear
        case .classic:
            GeometryReader { geo in
                ArtworkView(id: track.id, size: min(geo.size.width, geo.size.height))
                    .overlay(Glint(active: true).mask(ArtworkView(id: track.id, size: min(geo.size.width, geo.size.height))))
                    .shadow(color: .black.opacity(0.5), radius: 24, y: 12)
                    .scaleEffect(player.isPlaying ? 1 : 0.9)
                    .animation(.spring(response: 0.5, dampingFraction: 0.6), value: player.isPlaying)
                    .frame(width: geo.size.width, height: geo.size.height)
            }
        case .turntable:
            Turntable(id: track.id, playing: player.isPlaying)
        case .poster:
            Text(track.title.uppercased())
                .font(.inter(54, .heavy))
                .minimumScaleFactor(0.4)
                .lineLimit(4)
                .shadow(color: .black.opacity(0.7), radius: 10)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        case .lyrics:
            LyricsView(lines: lyrics)
        }
    }

    private func songInfo(_ track: Track) -> some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                Text(track.title).font(.inter(22, .bold)).lineLimit(1)
                Text(shownName(track.artist)).font(.inter(16, .medium)).foregroundStyle(Theme.dim).lineLimit(1)
            }
            Spacer(minLength: 0)
            Button {
                library.toggleFavorite(track.id)
            } label: {
                CircleIcon(name: library.isFavorite(track.id) ? "heart.fill" : "heart", size: 36)
                    .scaleEffect(library.isFavorite(track.id) ? 1.12 : 1)
                    .animation(.spring(response: 0.3, dampingFraction: 0.4), value: library.isFavorite(track.id))
            }
            .buttonStyle(PressStyle())
            Menu {
                Button { choosingStyle = true } label: { Label(tr("Cambiar estilo"), systemImage: "paintbrush") }
                Menu {
                    Button(tr("15 minutos")) { player.setSleepTimer(minutes: 15) }
                    Button(tr("30 minutos")) { player.setSleepTimer(minutes: 30) }
                    Button(tr("1 hora")) { player.setSleepTimer(minutes: 60) }
                    Button(tr("Al terminar la canción")) { player.sleepAfterTrack() }
                    Button(tr("Desactivar")) { player.setSleepTimer(minutes: 0) }
                } label: { Label(tr("Temporizador"), systemImage: "moon") }
                TrackMenu(track: track)
            } label: {
                CircleIcon(name: "ellipsis", size: 36)
            }
        }
    }

    @ViewBuilder private var currentLine: some View {
        CurrentLyric(lines: lyrics)
    }

    private var transport: some View {
        HStack {
            if small {
                shuffleButton
                Spacer()
            }
            skipButton(backwards: true)
            Spacer()
            playButton
            Spacer()
            skipButton(backwards: false)
            if small {
                Spacer()
                repeatButton
            }
        }
        .padding(.horizontal, small ? CGFloat(0) : CGFloat(14))
    }

    private var small: Bool { style == .classic || style == .turntable }

    private var shuffleButton: some View {
        Button { player.toggleShuffle() } label: {
            Image(systemName: "shuffle")
                .font(.system(size: 19, weight: .semibold))
                .opacity(player.shuffled ? 1.0 : 0.35)
                .modifier(ActiveBackground(active: player.shuffled))
        }
        .buttonStyle(PressStyle())
        .accessibilityLabel(tr("Aleatorio"))
        .accessibilityAddTraits(player.shuffled ? .isSelected : [])
    }

    private var repeatButton: some View {
        Button { player.cycleRepeat() } label: {
            Image(systemName: player.repeatMode == .one ? "repeat.1" : "repeat")
                .font(.system(size: 19, weight: .semibold))
                .opacity(player.repeatMode == .off ? 0.35 : 1.0)
                .modifier(ActiveBackground(active: player.repeatMode != .off))
        }
        .buttonStyle(PressStyle())
        .accessibilityLabel(player.repeatMode == .one ? tr("Repetir una") : tr("Repetir todo"))
        .accessibilityAddTraits(player.repeatMode != .off ? .isSelected : [])
    }

    private var playButton: some View {
        let height: CGFloat = small ? 32 : 42
        return Button { player.toggle() } label: {
            PlayPauseGlyph(playing: player.isPlaying, height: height)
                .frame(width: 70, height: 60)
        }
        .buttonStyle(PressStyle())
    }

    private func skipButton(backwards: Bool) -> some View {
        let height: CGFloat = small ? 22 : 30
        return Button {
            if backwards { player.previous() } else { player.next() }
        } label: {
            SkipGlyph(backwards: backwards, height: height)
                .frame(width: 64, height: 60)
        }
        .buttonStyle(PressStyle())
    }

    private var volume: some View {
        HStack(spacing: 10) {
            Image(systemName: "speaker.fill").font(.system(size: 11))
            SystemVolume().frame(height: 24)
            Image(systemName: "speaker.wave.3.fill").font(.system(size: 11))
        }
        .foregroundStyle(Theme.dim)
    }

    private var bottomRow: some View {
        HStack {
            HStack(spacing: 6) {
                RoutePicker().frame(width: 26, height: 26)
                Text(tr(player.outputName)).font(.inter(12, .semibold)).lineLimit(1)
            }
            .padding(.horizontal, 10)
            .frame(height: 34)
            .background(Color.white.opacity(0.12), in: Capsule())
            Spacer()
            HStack(spacing: 0) {
                pageButton(.lyrics, "quote.bubble.fill")
                pageButton(.queue, "list.bullet")
            }
            .background(Color.white.opacity(0.12), in: Capsule())
        }
    }

    private func pageButton(_ target: PlayerPage, _ icon: String) -> some View {
        Button { withAnimation(.easeInOut(duration: 0.25)) { page = page == target ? .main : target } } label: {
            Image(systemName: icon)
                .font(.system(size: 14, weight: .semibold))
                .frame(width: 52, height: 34)
                .background(page == target ? Color.white.opacity(0.2) : Color.clear, in: Capsule())
        }
        .buttonStyle(PressStyle())
    }

    private var lyricPeek: some View {
        Button { page = .lyrics } label: {
            CurrentLyric(lines: lyrics, fallback: tr("Letra"))
                .padding(.horizontal, 16)
                .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                .background(Color.white.opacity(0.1), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        }
        .buttonStyle(PressStyle())
    }

    // MARK: Letra y cola

    private func pageHeader(_ track: Track) -> some View {
        HStack(spacing: 12) {
            ArtworkView(id: track.id, size: 48)
            VStack(alignment: .leading) {
                Text(track.title).font(.inter(15, .bold)).lineLimit(1)
                Text(track.artist).font(.inter(12, .medium)).foregroundStyle(Theme.dim).lineLimit(1)
            }
            Spacer()
            Button { page = .main } label: { CircleIcon(name: "chevron.down", size: 34) }
                .buttonStyle(PressStyle())
        }
    }

    private var compactControls: some View {
        VStack(spacing: 8) {
            SeekBar()
            transport
            bottomRow
        }
    }

    private func lyricsPage(_ track: Track) -> some View {
        VStack(spacing: 10) {
            pageHeader(track)
            LyricsView(lines: lyrics).frame(maxWidth: .infinity, maxHeight: .infinity)
            compactControls
        }
    }

    private func queuePage(_ track: Track) -> some View {
        VStack(spacing: 10) {
            pageHeader(track)
            HStack(spacing: 8) {
                Chip(title: tr("Aleatorio"), selected: player.shuffled) { player.toggleShuffle() }
                Chip(title: player.repeatMode == .one ? tr("Repetir una") : tr("Repetir todo"),
                     selected: player.repeatMode != .off) { player.cycleRepeat() }
                Spacer()
            }
            QueueList()
            compactControls
        }
    }
}

// Highlight behind shuffle and repeat while they are on.
private struct ActiveBackground: ViewModifier {
    let active: Bool

    func body(content: Content) -> some View {
        content
            .frame(width: 40, height: 40)
            .background(Color.white.opacity(active ? 0.22 : 0), in: Circle())
            .frame(height: 50)
            .contentShape(Rectangle())
            .animation(.easeInOut(duration: 0.2), value: active)
    }
}

struct QueueList: View {
    @EnvironmentObject var library: Library
    @EnvironmentObject var player: Player

    var body: some View {
        let upcoming = player.upcoming
        List {
            Section {
                ForEach(Array(upcoming.enumerated()), id: \.offset) { offset, id in
                    if let track = library.track(id) {
                        Button { player.jump(to: player.index + 1 + offset) } label: { row(track) }
                            .buttonStyle(PressStyle())
                            .listRowBackground(Color.clear)
                            .listRowSeparator(.hidden)
                            .listRowInsets(EdgeInsets(top: 6, leading: 0, bottom: 6, trailing: 0))
                    }
                }
                .onMove { source, destination in
                    var ids = upcoming
                    ids.move(fromOffsets: source, toOffset: destination)
                    player.setUpcoming(ids)
                }
                .onDelete { offsets in
                    var ids = upcoming
                    ids.remove(atOffsets: offsets)
                    player.setUpcoming(ids)
                }
            } header: {
                Text(upcoming.isEmpty ? tr("No hay más canciones") : tr("A continuación"))
                    .font(.inter(13, .bold))
            }
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
    }

    private func row(_ track: Track) -> some View {
        HStack(spacing: 12) {
            ArtworkView(id: track.id, size: 44)
            VStack(alignment: .leading) {
                Text(track.title).font(.inter(14, .semibold)).lineLimit(1)
                Text(track.artist).font(.inter(12)).foregroundStyle(Theme.dim).lineLimit(1)
            }
            Spacer()
            Image(systemName: "line.3.horizontal").foregroundStyle(Theme.dim)
        }
        .foregroundStyle(.white)
    }
}

// Vistas pequeñas que sí observan el reloj, para no redibujar todo el reproductor.
struct SeekBar: View {
    @EnvironmentObject var player: Player
    @EnvironmentObject var clock: PlaybackClock
    @State private var dragging: Double? = nil

    var body: some View {
        let total = max(player.duration, 1)
        let shown = dragging ?? clock.time
        VStack(spacing: 0) {
            CapsuleBar(fraction: shown / total,
                       onChange: { dragging = $0 * total },
                       onEnd: { player.seek($0 * total); dragging = nil })
            HStack {
                Text(timeText(shown))
                Spacer()
                if let track = player.current {
                    Text((track.isHiRes ? "Hi-Res · " : "") + track.qualityText)
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)
                        .padding(.horizontal, 8).padding(.vertical, 2)
                        .background(Color.white.opacity(0.1), in: Capsule())
                }
                Spacer()
                Text(timeText(player.duration))
            }
            .font(.inter(11, .semibold).monospacedDigit())
            .foregroundStyle(Theme.dim)
        }
    }
}

struct CurrentLyric: View {
    @EnvironmentObject var clock: PlaybackClock
    let lines: [LyricLine]
    var fallback = " "

    var body: some View {
        let id = Lyrics.activeLine(lines, at: clock.time)
        let text = id.map { lines[$0].text } ?? fallback
        Text(text.isEmpty ? "• • •" : text)
            .font(.inter(15, .semibold))
            .lineLimit(1)
            .frame(maxWidth: .infinity, alignment: .leading)
    }
}

struct Turntable: View {
    let id: String
    let playing: Bool

    var body: some View {
        GeometryReader { geo in
            let side = min(geo.size.width, geo.size.height)
            ZStack(alignment: .topTrailing) {
                TimelineView(.animation(minimumInterval: 1.0 / 30, paused: !playing)) { context in
                    disc(side)
                        .rotationEffect(.degrees(context.date.timeIntervalSinceReferenceDate
                            .truncatingRemainder(dividingBy: 6) * 60))
                }
                Capsule()
                    .fill(Color(white: 0.75))
                    .frame(width: 7, height: side * 0.5)
                    .rotationEffect(.degrees(playing ? 24 : 0), anchor: .top)
                    .animation(.spring(response: 0.6, dampingFraction: 0.7), value: playing)
            }
            .frame(width: side, height: side)
            .frame(width: geo.size.width, height: geo.size.height)
        }
    }

    private func disc(_ side: CGFloat) -> some View {
        ZStack {
            Circle().fill(Color(white: 0.05))
            ForEach(0..<5, id: \.self) { ring in
                Circle()
                    .stroke(Color.white.opacity(0.07), lineWidth: 1)
                    .padding(CGFloat(ring) * side * 0.035 + 6)
            }
            CoverImage(id: id, iconSize: 40)
                .frame(width: side * 0.55, height: side * 0.55)
                .clipShape(Circle())
            Circle().fill(Color.black).frame(width: 14, height: 14)
        }
        .frame(width: side, height: side)
    }
}

struct SystemVolume: UIViewRepresentable {
    func makeUIView(context: Context) -> MPVolumeView {
        let view = MPVolumeView(frame: .zero)
        view.showsRouteButton = false
        view.tintColor = .white
        return view
    }

    func updateUIView(_ uiView: MPVolumeView, context: Context) {}
}

struct RoutePicker: UIViewRepresentable {
    func makeUIView(context: Context) -> AVRoutePickerView {
        let view = AVRoutePickerView()
        view.tintColor = .white
        view.activeTintColor = .white
        return view
    }

    func updateUIView(_ uiView: AVRoutePickerView, context: Context) {}
}
