import RhythMuseCore
import SwiftUI

// MARK: Portadas

struct CoverImage: View {
    @EnvironmentObject var library: Library
    let id: String
    var small = false
    var iconSize: CGFloat = 20

    var body: some View {
        Color.clear
            .overlay { content }
            .clipped()
    }

    @ViewBuilder private var content: some View {
        if let image = library.artwork(for: id, small: small) {
            Image(uiImage: image).resizable().scaledToFill()
        } else {
            let palette = Palette.placeholder(id)
            ZStack {
                LinearGradient(colors: [palette.main, palette.dark], startPoint: .topLeading, endPoint: .bottomTrailing)
                Image(systemName: "music.note")
                    .font(.system(size: iconSize, weight: .bold))
                    .foregroundStyle(.white.opacity(0.7))
            }
        }
    }
}

struct ArtworkView: View {
    @AppStorage("rounding") var rounding = 25.0
    let id: String
    var size: CGFloat = 48

    var body: some View {
        CoverImage(id: id, small: size <= 60, iconSize: size * 0.35)
            .frame(width: size, height: size)
            .clipShape(RoundedRectangle(cornerRadius: size * CGFloat(rounding) / 200, style: .continuous))
    }
}

struct LikedCover: View {
    var size: CGFloat

    var body: some View {
        ZStack {
            LinearGradient(colors: [Color(red: 0.18, green: 0.45, blue: 0.55), Color(red: 0.62, green: 0.24, blue: 0.22)],
                           startPoint: .topLeading, endPoint: .bottomTrailing)
            Image(systemName: "heart")
                .font(.system(size: size * 0.38, weight: .medium))
                .foregroundStyle(.white)
        }
        .frame(width: size, height: size)
        .clipShape(RoundedRectangle(cornerRadius: size * 0.12, style: .continuous))
    }
}

// MARK: Botones

@MainActor
enum Haptics {
    private static let generator = UIImpactFeedbackGenerator(style: .soft)
    static func tap() { generator.impactOccurred() }
}

// Shared by every button style, so they all react the same way.
// A quick tap lasts only a few milliseconds, so the shrunken state is held long enough to be
// seen and then springs back with a small bounce.
struct PressEffect: ViewModifier {
    let pressed: Bool
    @State private var down = false
    @State private var since = Date.distantPast
    @State private var round = 0

    func body(content: Content) -> some View {
        content
            .scaleEffect(down ? 0.82 : 1)
            .opacity(down ? 0.6 : 1)
            .onChange(of: pressed) { isPressed in
                round += 1
                let current = round
                if isPressed {
                    since = Date()
                    Haptics.tap()
                    withAnimation(.easeOut(duration: 0.1)) { down = true }
                } else {
                    let wait = max(0, 0.16 - Date().timeIntervalSince(since))
                    DispatchQueue.main.asyncAfter(deadline: .now() + wait) {
                        guard current == round else { return }
                        withAnimation(.spring(response: 0.4, dampingFraction: 0.4)) { down = false }
                    }
                }
            }
    }
}

struct PillStyle: ButtonStyle {
    var filled = true

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.inter(15, .semibold))
            .padding(.horizontal, 22)
            .frame(height: 38)
            .foregroundStyle(filled ? Color.black : Color.white)
            .background(filled ? Color(white: 0.85) : Color.white.opacity(0.14), in: Capsule())
            .modifier(PressEffect(pressed: configuration.isPressed))
    }
}

struct PressStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.modifier(PressEffect(pressed: configuration.isPressed))
    }
}

// For plain text buttons: keeps the accent color.
struct TextPressStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .foregroundStyle(.tint)
            .modifier(PressEffect(pressed: configuration.isPressed))
    }
}

struct CircleIcon: View {
    let name: String
    var size: CGFloat = 38

    var body: some View {
        Image(systemName: name)
            .font(.system(size: size * 0.4, weight: .semibold))
            .foregroundStyle(.white)
            .frame(width: size, height: size)
            .background(Color.white.opacity(0.14), in: Circle())
    }
}

struct Chip: View {
    let title: String
    let selected: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(.inter(13, .semibold))
                .padding(.horizontal, 16)
                .frame(height: 34)
                .background(selected ? Theme.selected : Theme.chip, in: Capsule())
                .animation(.easeInOut(duration: 0.2), value: selected)
        }
        .buttonStyle(PressStyle())
    }
}

struct BackButton: View {
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        Button { dismiss() } label: { CircleIcon(name: "chevron.left") }
            .buttonStyle(PressStyle())
    }
}

struct SearchField: View {
    let prompt: String
    @Binding var text: String

    var body: some View {
        HStack {
            TextField(prompt, text: $text)
                .font(.inter(15, .medium))
                .autocorrectionDisabled()
                .submitLabel(.search)
            if !text.isEmpty {
                Button { text = "" } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(Theme.dim) }
                    .buttonStyle(PressStyle())
            }
        }
        .padding(.horizontal, 18)
        .frame(height: 48)
        .background(Theme.card, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
    }
}

struct SectionTitle: View {
    let title: String
    var route: Route? = nil

    var body: some View {
        if let route {
            NavigationLink(value: route) {
                HStack(spacing: 6) {
                    Text(title).font(.inter(18, .bold))
                    Image(systemName: "chevron.right").font(.system(size: 13, weight: .bold)).foregroundStyle(Theme.dim)
                    Spacer()
                }
            }
            .buttonStyle(PressStyle())
        } else {
            Text(title).font(.inter(18, .bold)).frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

// MARK: Filas

struct TrackMenu: View {
    @EnvironmentObject var library: Library
    @EnvironmentObject var player: Player
    @EnvironmentObject var ui: UIState
    let track: Track
    var playlistID: UUID? = nil
    var scope: [String]? = nil      // set in song lists, enables "Select"

    var body: some View {
        if let scope {
            Button { ui.selection = TrackSelection(ids: [track.id], scope: scope, playlistID: playlistID) } label: {
                Label(tr("Seleccionar"), systemImage: "checkmark.circle")
            }
        }
        Button { player.playNext(track.id) } label: { Label(tr("Reproducir a continuación"), systemImage: "text.insert") }
        Button { player.addToQueue(track.id) } label: { Label(tr("Añadir a la cola"), systemImage: "text.append") }
        Button { library.toggleFavorite(track.id) } label: {
            Label(library.isFavorite(track.id) ? tr("Quitar de favoritos") : tr("Añadir a favoritos"),
                  systemImage: library.isFavorite(track.id) ? "heart.slash" : "heart")
        }
        Button { ui.editing = track } label: { Label(tr("Editar información"), systemImage: "pencil") }
        Button { ui.addToPlaylist = TrackBatch(trackIDs: [track.id]) } label: { Label(tr("Añadir a una lista"), systemImage: "plus.circle") }
        Button { ui.go(to: .album(track.album)) } label: { Label(tr("Ir al álbum"), systemImage: "square.stack") }
        Button { ui.go(to: .artist(track.artist)) } label: { Label(tr("Ir al artista"), systemImage: "music.mic") }
        if let playlistID {
            Button { library.remove(track.id, from: playlistID) } label: {
                Label(tr("Quitar de esta lista"), systemImage: "minus.circle")
            }
        }
        Button(role: .destructive) { ui.toDelete = [track] } label: { Label(tr("Borrar archivo"), systemImage: "trash") }
    }
}

struct TrackRow: View {
    @EnvironmentObject var library: Library
    @EnvironmentObject var player: Player
    @EnvironmentObject var ui: UIState
    let track: Track
    var number: Int? = nil
    var playlistID: UUID? = nil
    var scope: [String] = []
    let action: () -> Void

    // Swipe right: play next. Swipe left: favorite.
    @GestureState var drag: (horizontal: Bool?, width: CGFloat) = (nil, 0)
    let threshold: CGFloat = 72

    var body: some View {
        if let selection = ui.selection {
            HStack(spacing: 12) {
                Image(systemName: selection.ids.contains(track.id) ? "checkmark.circle.fill" : "circle")
                    .font(.system(size: 22))
                    .foregroundStyle(selection.ids.contains(track.id) ? AnyShapeStyle(.tint) : AnyShapeStyle(Theme.dim))
                info
            }
            .onTapGesture { ui.selection?.toggle(track.id) }
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(selection.ids.contains(track.id) ? [.isButton, .isSelected] : .isButton)
        } else {
            swipeable
        }
    }

    private var swipeable: some View {
        ZStack {
            HStack {
                swipeIcon("text.insert", active: drag.width >= threshold)
                    .opacity(drag.width > 0 ? 1 : 0)
                Spacer()
                swipeIcon(library.isFavorite(track.id) ? "heart.slash.fill" : "heart.fill",
                          active: drag.width <= -threshold)
                    .opacity(drag.width < 0 ? 1 : 0)
            }
            row.offset(x: drag.width)
        }
        .animation(.spring(response: 0.3, dampingFraction: 0.8), value: drag.width == 0)
        .simultaneousGesture(swipe)
        .contextMenu { TrackMenu(track: track, playlistID: playlistID, scope: scope) }
    }

    private var row: some View {
        HStack(spacing: 12) {
            // A tap gesture, not a Button: a Button would still fire at the end of a swipe.
            info
                .onTapGesture(perform: action)
                .accessibilityElement(children: .combine)
                .accessibilityAddTraits(.isButton)
                .accessibilityAction(named: Text(tr("Reproducir a continuación"))) { player.playNext(track.id) }
            Menu {
                TrackMenu(track: track, playlistID: playlistID, scope: scope)
            } label: {
                Image(systemName: "ellipsis")
                    .foregroundStyle(.white)
                    .frame(width: 36, height: 44)
                    .contentShape(Rectangle())
            }
        }
    }

    private func swipeIcon(_ name: String, active: Bool) -> some View {
        Image(systemName: name)
            .font(.system(size: 18, weight: .bold))
            .foregroundStyle(active ? AnyShapeStyle(Color.black) : AnyShapeStyle(.tint))
            .frame(width: 44, height: 44)
            .background(active ? AnyShapeStyle(.tint) : AnyShapeStyle(Theme.card), in: Circle())
    }

    private var swipe: some Gesture {
        DragGesture(minimumDistance: 20, coordinateSpace: .global)
            .updating($drag) { value, state, _ in
                // The direction is decided once, so vertical scrolling never drags the row.
                if state.horizontal == nil {
                    state.horizontal = abs(value.translation.width) > abs(value.translation.height) * 1.5
                        && value.startLocation.x > 32      // left edge is the back gesture
                }
                if state.horizontal == true { state.width = min(max(value.translation.width, -110), 110) }
            }
            .onEnded { value in
                let width = value.translation.width
                guard value.startLocation.x > 32, abs(width) >= threshold,
                      abs(width) > abs(value.translation.height) * 1.5 else { return }
                if width > 0 { player.playNext(track.id) } else { library.toggleFavorite(track.id) }
                Haptics.tap()
            }
    }

    private var info: some View {
        HStack(spacing: 12) {
            if let number {
                Text("\(number)").font(.inter(16, .bold)).foregroundStyle(Theme.dim).frame(width: 22)
            }
            ArtworkView(id: track.id, size: 48)
            VStack(alignment: .leading, spacing: 3) {
                Text(track.title)
                    .font(.inter(15, .semibold))
                    .foregroundStyle(player.current?.id == track.id ? AnyShapeStyle(.tint) : AnyShapeStyle(.white))
                    .lineLimit(1)
                Text("\(shownName(track.artist)) • \(timeText(track.duration))")
                    .font(.inter(12, .medium))
                    .foregroundStyle(Theme.dim)
                    .lineLimit(1)
            }
            Spacer(minLength: 0)
            if player.current?.id == track.id {
                PlayingBars(playing: player.isPlaying)
            }
            if library.isFavorite(track.id) {
                Image(systemName: "heart.fill").font(.system(size: 11)).foregroundStyle(.tint)
            }
        }
        .contentShape(Rectangle())
    }
}

// MARK: Barra deslizante en cápsula

struct CapsuleBar: View {
    let fraction: Double
    var onChange: (Double) -> Void
    var onEnd: (Double) -> Void
    @State var dragging = false

    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                Capsule().fill(Color.white.opacity(0.24))
                Rectangle()
                    .fill(Color.white.opacity(dragging ? 1 : 0.85))
                    .frame(width: geo.size.width * CGFloat(min(max(fraction, 0), 1)))
            }
            .clipShape(Capsule())
            .frame(height: dragging ? 14 : 7)
            .frame(maxHeight: .infinity)
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { value in
                        dragging = true
                        onChange(Double(min(max(value.location.x / geo.size.width, 0), 1)))
                    }
                    .onEnded { value in
                        dragging = false
                        onEnd(Double(min(max(value.location.x / geo.size.width, 0), 1)))
                    }
            )
            .animation(.spring(response: 0.3, dampingFraction: 0.7), value: dragging)
        }
        .frame(height: 28)
    }
}

struct LabeledSlider: View {
    let title: String
    let value: String
    let binding: Binding<Double>
    let range: ClosedRange<Double>
    let step: Double

    var body: some View {
        VStack(spacing: 4) {
            HStack {
                Text(title).font(.inter(14, .semibold))
                Spacer()
                Text(value).font(.inter(13, .medium)).foregroundStyle(Theme.dim)
            }
            Slider(value: binding, in: range, step: step)
        }
    }
}

// MARK: Botones de reproducción

struct PlayPauseGlyph: View {
    @Environment(\.accessibilityReduceMotion) var reduceMotion
    let playing: Bool
    var height: CGFloat

    var body: some View {
        ZStack {
            Image(systemName: playing ? "pause.fill" : "play.fill")
                .font(.system(size: height, weight: .semibold))
                .id(playing)
                .transition(reduceMotion ? .opacity : .scale(scale: 0.4).combined(with: .opacity))
        }
        .frame(width: height * 1.2, height: height * 1.2)
        .animation(.spring(response: 0.3, dampingFraction: 0.6), value: playing)
    }
}

struct SkipGlyph: View {
    var backwards = false
    var height: CGFloat

    var body: some View {
        Image(systemName: backwards ? "backward.fill" : "forward.fill")
            .font(.system(size: height, weight: .semibold))
    }
}

// Barras que se mueven junto a la canción que está sonando.
struct PlayingBars: View {
    @Environment(\.accessibilityReduceMotion) var reduceMotion
    let playing: Bool

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 20, paused: !playing || reduceMotion)) { context in
            let t = context.date.timeIntervalSinceReferenceDate
            HStack(alignment: .bottom, spacing: 2) {
                ForEach(0..<3, id: \.self) { i in
                    Capsule()
                        .frame(width: 3, height: playing ? 5 + 9 * abs(sin(t * (3.1 + Double(i)) + Double(i))) : 5)
                }
            }
            .frame(height: 14, alignment: .bottom)
        }
        .foregroundStyle(.tint)
    }
}
