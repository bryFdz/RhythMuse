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

struct PillStyle: ButtonStyle {
    var filled = true

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.inter(15, .semibold))
            .padding(.horizontal, 22)
            .frame(height: 38)
            .foregroundStyle(filled ? Color.black : Color.white)
            .background(filled ? Color(white: 0.85) : Color.white.opacity(0.14), in: Capsule())
            .scaleEffect(configuration.isPressed ? 0.95 : 1)
            .animation(.spring(response: 0.3, dampingFraction: 0.6), value: configuration.isPressed)
    }
}

struct PressStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.85 : 1)
            .opacity(configuration.isPressed ? 0.7 : 1)
            .animation(.spring(response: 0.3, dampingFraction: 0.5), value: configuration.isPressed)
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
        }
        .buttonStyle(.plain)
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
            .buttonStyle(.plain)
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

    var body: some View {
        Button { player.playNext(track.id) } label: { Label("Reproducir a continuación", systemImage: "text.insert") }
        Button { player.addToQueue(track.id) } label: { Label("Añadir a la cola", systemImage: "text.append") }
        Button { library.toggleFavorite(track.id) } label: {
            Label(library.isFavorite(track.id) ? "Quitar de favoritos" : "Añadir a favoritos",
                  systemImage: library.isFavorite(track.id) ? "heart.slash" : "heart")
        }
        Button { ui.addToPlaylist = track } label: { Label("Añadir a una lista", systemImage: "plus.circle") }
        Button { ui.go(to: .album(track.album)) } label: { Label("Ir al álbum", systemImage: "square.stack") }
        Button { ui.go(to: .artist(track.artist)) } label: { Label("Ir al artista", systemImage: "music.mic") }
        if let playlistID {
            Button { library.remove(track.id, from: playlistID) } label: {
                Label("Quitar de esta lista", systemImage: "minus.circle")
            }
        }
        Button(role: .destructive) { ui.toDelete = track } label: { Label("Borrar archivo", systemImage: "trash") }
    }
}

struct TrackRow: View {
    @EnvironmentObject var library: Library
    @EnvironmentObject var player: Player
    let track: Track
    var number: Int? = nil
    var playlistID: UUID? = nil
    let action: () -> Void

    var body: some View {
        HStack(spacing: 12) {
            Button(action: action) { info }
                .buttonStyle(.plain)
            Menu {
                TrackMenu(track: track, playlistID: playlistID)
            } label: {
                Image(systemName: "ellipsis")
                    .foregroundStyle(.white)
                    .frame(width: 36, height: 44)
                    .contentShape(Rectangle())
            }
        }
        .contextMenu { TrackMenu(track: track, playlistID: playlistID) }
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
                Text("\(track.artist) • \(timeText(track.duration))")
                    .font(.inter(12, .medium))
                    .foregroundStyle(Theme.dim)
                    .lineLimit(1)
            }
            Spacer(minLength: 0)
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

// MARK: Botones de reproducción (formas tomadas de Mochy, GPL-3.0)

struct PlayTriangle: Shape {
    func path(in rect: CGRect) -> Path {
        let scale = min(rect.width / 119.25, rect.height / 131.26)
        let ox = rect.midX - 119.25 * scale / 2
        let oy = rect.midY - 131.26 * scale / 2
        func p(_ x: CGFloat, _ y: CGFloat) -> CGPoint {
            CGPoint(x: ox + (x - 392.75) * scale, y: oy + (y - 14.87) * scale)
        }
        var path = Path()
        path.move(to: p(501.5, 62.31))
        path.addCurve(to: p(501.5, 98.69), control1: p(515.5, 70.4), control2: p(515.5, 90.6))
        path.addLine(to: p(424.25, 143.29))
        path.addCurve(to: p(392.75, 125.1), control1: p(410.25, 151.37), control2: p(392.75, 141.27))
        path.addLine(to: p(392.75, 35.9))
        path.addCurve(to: p(424.25, 17.71), control1: p(392.75, 19.73), control2: p(410.25, 9.63))
        path.closeSubpath()
        return path
    }
}

struct SkipTriangles: Shape {
    func path(in rect: CGRect) -> Path {
        let scale = min(rect.width / 157.32, rect.height / 116.66)
        let ox = rect.midX - 157.32 * scale / 2
        let oy = rect.midY - 116.66 * scale / 2
        var path = Path()
        for shift in [CGFloat(0), CGFloat(61)] {
            func p(_ x: CGFloat, _ y: CGFloat) -> CGPoint {
                CGPoint(x: ox + (x - 756.25 + shift) * scale, y: oy + (y - 22.67) * scale)
            }
            path.move(to: p(845.77, 68.44))
            path.addCurve(to: p(845.77, 93.56), control1: p(854.83, 74.36), control2: p(854.83, 87.64))
            path.addLine(to: p(779.45, 136.86))
            path.addCurve(to: p(756.25, 124.3), control1: p(769.47, 143.38), control2: p(756.25, 136.22))
            path.addLine(to: p(756.25, 37.7))
            path.addCurve(to: p(779.45, 25.14), control1: p(756.25, 25.78), control2: p(769.47, 18.62))
            path.closeSubpath()
        }
        return path
    }
}

struct PlayPauseGlyph: View {
    let playing: Bool
    var height: CGFloat

    var body: some View {
        ZStack {
            if playing {
                HStack(spacing: height * 0.145) {
                    Capsule().frame(width: height * 0.29, height: height * 0.86)
                    Capsule().frame(width: height * 0.29, height: height * 0.86)
                }
                .transition(.scale.combined(with: .opacity))
            } else {
                PlayTriangle()
                    .frame(width: height * 0.91, height: height)
                    .offset(x: height * 0.06)
                    .transition(.scale.combined(with: .opacity))
            }
        }
        .frame(width: height * 1.15, height: height * 1.15)
        .animation(.spring(response: 0.3, dampingFraction: 0.5), value: playing)
    }
}

struct SkipGlyph: View {
    var backwards = false
    var height: CGFloat

    var body: some View {
        SkipTriangles()
            .frame(width: height * 1.35, height: height)
            .scaleEffect(x: backwards ? -1 : 1, y: 1)
    }
}
