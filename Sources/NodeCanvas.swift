import SwiftUI
import UniformTypeIdentifiers

// The node screen, modelled on Mochy's app manager: a dot grid that pans and pinches,
// cables pulled out of ports, and dropping a cable on empty canvas offers a new node.
struct NodesView: View {
    @StateObject private var store = FlowStore()
    @State private var pan = CGSize.zero
    @State private var zoom: CGFloat = 1
    @State private var panStart: CGSize? = nil
    @State private var zoomStart: (zoom: CGFloat, pan: CGSize)? = nil
    @State private var dragged: (id: UUID, origin: CGPoint)? = nil
    @State private var cable: (from: UUID, end: CGPoint)? = nil
    @State private var dropped: (from: UUID, world: CGPoint)? = nil
    @State private var editing: FlowNode? = nil
    @State private var running: FlowNode? = nil
    @State private var viewport = CGSize.zero
    @State private var addingLink = false
    @State private var importing = false
    @State private var link = ""
    @State private var notice = ""

    private let size = CGSize(width: 196, height: 74)
    private let grid: CGFloat = 20

    var body: some View {
        VStack(spacing: 8) {
            header
            if store.problem {
                DataProblemCard(title: tr("No se pudieron leer tus nodos"), fileName: "nodes-ilegible",
                                bytes: store.unreadableBytes, hasLastGood: store.hasLastGood,
                                retry: store.retry, restore: store.restoreLastGood, startFresh: store.startFresh)
                Spacer()
            } else {
                canvas
            }
        }
        .padding(.horizontal, 12)
        .padding(.top, 8)
        .padding(.bottom, 140)
        .background(Theme.background)
        .sheet(item: $editing) { node in NodeEditor(store: store, node: node) }
        .sheet(item: $running) { node in FlowRunView(nodes: store.nodes, start: node) }
        .alert(tr("Añadir enlace o API"), isPresented: $addingLink) {
            TextField("https://", text: $link)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
            Button(tr("Añadir")) { addLink() }
            Button(tr("Cancelar"), role: .cancel) {}
        } message: {
            Text(tr("Pega un archivo de audio, una API que responda en JSON o una configuración compartida. En una API, escribe {query} donde va la búsqueda."))
        }
        .fileImporter(isPresented: $importing, allowedContentTypes: [.json]) { result in
            guard case .success(let url) = result else { return }
            let access = url.startAccessingSecurityScopedResource()
            defer { if access { url.stopAccessingSecurityScopedResource() } }
            let ok = (try? Data(contentsOf: url)).map { store.importSetup($0) } ?? false
            notice = ok ? tr("Configuración importada") : tr("Ese archivo no contiene nodos")
        }
        .confirmationDialog(tr("Añadir nodo aquí"),
                            isPresented: Binding(get: { dropped != nil }, set: { if !$0 { dropped = nil } }),
                            titleVisibility: .visible, presenting: dropped) { drop in
            ForEach(NodeKind.allCases.filter { kind in node(drop.from)?.accepts(kind) == true }, id: \.self) { kind in
                Button(kind.title) {
                    let id = store.add(kind, at: snap(CGPoint(x: drop.world.x - size.width / 2, y: drop.world.y)))
                    store.connect(drop.from, to: id)
                }
            }
        }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                BackButton()
                Text(tr("Nodos")).font(.inter(24, .heavy))
                Spacer()
                Button { fit() } label: { CircleIcon(name: "scope") }
                    .buttonStyle(PressStyle())
                    .accessibilityLabel(tr("Centrar"))
                Menu {
                    Button { link = ""; addingLink = true } label: { Label(tr("Añadir enlace o API"), systemImage: "link") }
                    Menu(tr("Nodo vacío")) {
                        ForEach(NodeKind.allCases, id: \.self) { kind in
                            Button {
                                let spot = world(CGPoint(x: viewport.width / 2, y: viewport.height / 3))
                                store.add(kind, at: snap(CGPoint(x: spot.x - size.width / 2, y: spot.y)))
                            } label: { Label(kind.title, systemImage: kind.icon) }
                        }
                    }
                    Button("iTunes 30 s") { store.addPreviews(); fit() }
                    Button(tr("Enviar a Telegram")) { store.addSendFlow(); fit() }
                    Divider()
                    Button { importing = true } label: { Label(tr("Importar configuración"), systemImage: "square.and.arrow.down") }
                    Button {
                        UIPasteboard.general.string = store.exportText
                        notice = tr("Copiada al portapapeles, sin las cabeceras")
                    } label: { Label(tr("Copiar configuración"), systemImage: "doc.on.clipboard") }
                } label: {
                    CircleIcon(name: "plus")
                }
                .disabled(store.problem)
            }
            Text(notice.isEmpty ? tr("Arrastra el fondo para moverte y pellizca para ampliar. Une nodos tirando de sus puntos.") : notice)
                .font(.inter(12, .medium))
                .foregroundStyle(Theme.dim)
        }
        .padding(.horizontal, 8)
    }

    private func addLink() {
        let address = link
        notice = tr("Leyendo el enlace…")
        Task { @MainActor in
            do {
                notice = try await store.addLink(address)
                fit()
            } catch {
                notice = error.localizedDescription
            }
        }
    }

    // MARK: Geometry

    private func node(_ id: UUID?) -> FlowNode? { store.nodes.first { $0.id == id } }

    private func screen(_ point: CGPoint) -> CGPoint {
        CGPoint(x: point.x * zoom + pan.width, y: point.y * zoom + pan.height)
    }

    private func world(_ point: CGPoint) -> CGPoint {
        CGPoint(x: (point.x - pan.width) / zoom, y: (point.y - pan.height) / zoom)
    }

    private func origin(_ node: FlowNode) -> CGPoint {
        if let dragged, dragged.id == node.id { return dragged.origin }
        return CGPoint(x: node.x, y: node.y)
    }

    private func input(_ node: FlowNode) -> CGPoint { CGPoint(x: origin(node).x + size.width / 2, y: origin(node).y) }
    private func output(_ node: FlowNode) -> CGPoint { CGPoint(x: origin(node).x + size.width / 2, y: origin(node).y + size.height) }

    private func snap(_ point: CGPoint) -> CGPoint {
        CGPoint(x: (point.x / grid).rounded() * grid, y: (point.y / grid).rounded() * grid)
    }

    // The node a cable would land on: anywhere over a compatible card, with a little margin.
    private func target(for from: UUID, at point: CGPoint) -> FlowNode? {
        guard let source = node(from) else { return nil }
        return store.nodes.last { other in
            other.id != from && source.accepts(other.kind)
                && CGRect(origin: origin(other), size: size).insetBy(dx: -24, dy: -24).contains(point)
        }
    }

    private func setZoom(_ value: CGFloat, from: (zoom: CGFloat, pan: CGSize)) {
        let next = min(max(value, 0.35), 2)
        let centre = CGPoint(x: viewport.width / 2, y: viewport.height / 2)
        let ratio = next / from.zoom
        zoom = next
        pan = CGSize(width: centre.x - (centre.x - from.pan.width) * ratio,
                     height: centre.y - (centre.y - from.pan.height) * ratio)
    }

    private func fit() {
        guard viewport.width > 0, !store.nodes.isEmpty else { return }
        let minX = CGFloat(store.nodes.map(\.x).min() ?? 0), minY = CGFloat(store.nodes.map(\.y).min() ?? 0)
        let width = CGFloat(store.nodes.map(\.x).max() ?? 0) - minX + size.width
        let height = CGFloat(store.nodes.map(\.y).max() ?? 0) - minY + size.height
        withAnimation(.spring(response: 0.4, dampingFraction: 0.85)) {
            zoom = min(max(min((viewport.width - 40) / width, (viewport.height - 40) / height), 0.35), 1)
            pan = CGSize(width: (viewport.width - width * zoom) / 2 - minX * zoom,
                         height: (viewport.height - height * zoom) / 2 - minY * zoom)
        }
    }

    // MARK: Canvas

    private var canvas: some View {
        GeometryReader { geo in
            ZStack {
                dots
                    .contentShape(Rectangle())
                    .gesture(DragGesture(minimumDistance: 4, coordinateSpace: .global)
                        .onChanged { value in
                            guard zoomStart == nil else { return }
                            let start = panStart ?? pan
                            panStart = start
                            pan = CGSize(width: start.width + value.translation.width,
                                         height: start.height + value.translation.height)
                        }
                        .onEnded { _ in panStart = nil })
                cables
                ForEach(store.nodes) { item in
                    card(item)
                        .scaleEffect(zoom)
                        .position(screen(CGPoint(x: origin(item).x + size.width / 2, y: origin(item).y + size.height / 2)))
                }
                if store.nodes.isEmpty {
                    Text(tr("Lienzo vacío. Pulsa + para añadir un enlace, una API o un nodo."))
                        .font(.inter(13, .medium))
                        .foregroundStyle(Theme.dim)
                        .multilineTextAlignment(.center)
                        .padding(30)
                        .allowsHitTesting(false)
                }
            }
            .coordinateSpace(name: "canvas")
            .simultaneousGesture(MagnificationGesture()
                .onChanged { value in
                    let start: (zoom: CGFloat, pan: CGSize) = zoomStart ?? (zoom: zoom, pan: pan)
                    zoomStart = start
                    panStart = nil
                    setZoom(start.zoom * value, from: start)
                }
                .onEnded { _ in zoomStart = nil })
            .onAppear {
                viewport = geo.size
                fit()
            }
        }
        .background(Color.white.opacity(0.03))
        .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
    }

    private var dots: some View {
        Canvas { context, area in
            var step = grid * zoom
            while step < 14 { step *= 2 }
            var x = pan.width.truncatingRemainder(dividingBy: step)
            while x < area.width {
                var y = pan.height.truncatingRemainder(dividingBy: step)
                while y < area.height {
                    context.fill(Path(ellipseIn: CGRect(x: x - 1, y: y - 1, width: 2, height: 2)),
                                 with: .color(.white.opacity(0.16)))
                    y += step
                }
                x += step
            }
        }
    }

    private var cables: some View {
        ZStack {
            Path { path in
                for item in store.nodes {
                    guard let next = node(item.next), cable?.from != item.id else { continue }
                    curve(&path, from: screen(output(item)), to: screen(input(next)))
                }
            }
            .stroke(.tint, style: StrokeStyle(lineWidth: 2.5, lineCap: .round))
            Path { path in
                if let cable, let source = node(cable.from) {
                    curve(&path, from: screen(output(source)), to: screen(cable.end))
                }
            }
            .stroke(Color.white, style: StrokeStyle(lineWidth: 2.5, lineCap: .round, dash: [6, 6]))
        }
        .allowsHitTesting(false)
    }

    private func curve(_ path: inout Path, from: CGPoint, to: CGPoint) {
        let bend = max(abs(to.y - from.y) / 2, 40 * zoom)
        path.move(to: from)
        path.addCurve(to: to, control1: CGPoint(x: from.x, y: from.y + bend), control2: CGPoint(x: to.x, y: to.y - bend))
    }

    private func card(_ item: FlowNode) -> some View {
        let lit = cable.map { target(for: $0.from, at: $0.end)?.id == item.id } ?? false
        let possible = cable.map { node($0.from)?.accepts(item.kind) == true } ?? false
        return HStack(spacing: 8) {
            Image(systemName: item.kind.icon).foregroundStyle(.tint)
            VStack(alignment: .leading, spacing: 2) {
                Text(item.name).font(.inter(13, .bold)).lineLimit(1)
                Text(item.kind.title).font(.inter(11, .medium)).foregroundStyle(Theme.dim)
            }
            Spacer(minLength: 0)
            if !item.problems(in: store.nodes).isEmpty {
                Image(systemName: "exclamationmark.triangle.fill").font(.system(size: 12)).foregroundStyle(.yellow)
            }
            if item.canRun {
                Button { running = item } label: {
                    Image(systemName: "play.fill").frame(width: 34, height: 44).contentShape(Rectangle())
                }
            }
        }
        .padding(.horizontal, 12)
        .frame(width: size.width, height: size.height)
        .background(Theme.card, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous)
            .stroke(Color.white.opacity(lit ? 1 : possible ? 0.45 : 0.08), lineWidth: lit ? 2.5 : 1))
        .contentShape(Rectangle())
        .onTapGesture { editing = item }
        .gesture(DragGesture(minimumDistance: 6, coordinateSpace: .global)
            .onChanged { value in dragged = (item.id, moved(item, by: value.translation)) }
            .onEnded { value in
                store.move(item.id, to: snap(moved(item, by: value.translation)))
                dragged = nil
            })
        .overlay(alignment: .top) { if item.hasInput { port(filled: store.nodes.contains { $0.next == item.id }).offset(y: -22) } }
        .overlay(alignment: .bottom) {
            if item.hasOutput {
                port(filled: item.next != nil)
                    .offset(y: 22)
                    .highPriorityGesture(cableDrag(item))
                    .accessibilityLabel(tr("Conectar con"))
            }
        }
    }

    private func moved(_ item: FlowNode, by translation: CGSize) -> CGPoint {
        CGPoint(x: CGFloat(item.x) + translation.width / zoom, y: CGFloat(item.y) + translation.height / zoom)
    }

    private func port(filled: Bool) -> some View {
        Circle()
            .fill(filled ? AnyShapeStyle(.tint) : AnyShapeStyle(Theme.background))
            .overlay(Circle().stroke(Color.white.opacity(0.7), lineWidth: 2))
            .frame(width: 16, height: 16)
            .frame(width: 44, height: 44)      // comfortable touch area
            .contentShape(Rectangle())
    }

    // Dropping on a card connects. Dropping on empty canvas unplugs, or offers a new node.
    private func cableDrag(_ item: FlowNode) -> some Gesture {
        DragGesture(minimumDistance: 4, coordinateSpace: .named("canvas"))
            .onChanged { value in cable = (item.id, world(value.location)) }
            .onEnded { value in
                let end = world(value.location)
                cable = nil
                if let found = target(for: item.id, at: end) {
                    store.connect(item.id, to: found.id)
                } else if item.next != nil {
                    store.connect(item.id, to: nil)
                } else {
                    dropped = (item.id, end)
                }
                UIImpactFeedbackGenerator(style: .light).impactOccurred()
            }
    }
}
