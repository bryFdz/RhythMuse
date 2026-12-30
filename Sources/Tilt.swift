import Combine
import CoreMotion
import SwiftUI

// Parallax driven by the gyroscope. It integrates rotation instead of reading gravity, so it
// works in any posture (upright, lying down), and it drifts back to centre on its own.

// Flagship/Poster and Classic/Turntable are tuned separately.
enum TiltGroup: String, CaseIterable {
    case full, square

    var title: String {
        self == .full ? "Flagship / \(tr("Póster"))" : "\(tr("Clásico")) / \(tr("Tocadiscos"))"
    }
}

enum TiltLayer: String, CaseIterable {
    case background, cover, controls

    var title: String {
        switch self {
        case .background: return tr("Fondo")
        case .cover: return tr("Portada")
        case .controls: return tr("Texto y botones")
        }
    }

    func key(_ group: TiltGroup, _ name: String) -> String { "tilt.\(group.rawValue).\(rawValue).\(name)" }

    // Flagship and Poster: background and cover follow the phone, the interface goes against it.
    // Classic and Turntable: everything goes against it together.
    func follows(_ group: TiltGroup) -> Bool { group == .full && self != .controls }

    func amount(_ group: TiltGroup) -> Double { group == .full && self != .controls ? 14 : 9 }
}

enum TiltSettings {
    static let sensitivity = (key: "tilt.sensitivity", value: 2.5)
    static let smoothness = (key: "tilt.smoothness", value: 0.6)
    static let recenter = (key: "tilt.recenter", value: 2.5)     // seconds
    static let threshold = (key: "tilt.threshold", value: 0.8)   // points
    static let rotation = (key: "tilt.rotation", value: 3.0)     // degrees of 3D tilt on the cover
    static let glint = (key: "tilt.glint", value: 0.18)          // opacity of the light reflection

    static var all: [(key: String, value: Double)] { [sensitivity, smoothness, recenter, threshold, rotation, glint] }

    static func read(_ setting: (key: String, value: Double)) -> Double {
        UserDefaults.standard.object(forKey: setting.key) as? Double ?? setting.value
    }

    private static var layerKeys: [String] {
        TiltGroup.allCases.flatMap { group in
            TiltLayer.allCases.flatMap { layer in ["on", "amount", "follows"].map { layer.key(group, $0) } }
        }
    }

    static func reset() {
        (all.map(\.key) + layerKeys).forEach { UserDefaults.standard.removeObject(forKey: $0) }
    }

    // What the user sends back to turn their values into the defaults.
    static var summary: String {
        var lines = all.map { "\($0.key) = \(String(format: "%.2f", read($0)))" }
        lines += layerKeys.compactMap { key in UserDefaults.standard.object(forKey: key).map { "\(key) = \($0)" } }
        return lines.joined(separator: "\n")
    }
}

// One shared sensor, so every layer moves in the same frame. It runs only while a layer is visible.
final class TiltSensor: ObservableObject {
    static let shared = TiltSensor()

    // -1...1 on each axis, pointing toward the side the phone is turned to.
    @Published private(set) var amount = CGSize.zero

    private let manager = CMMotionManager()
    private var angle = (x: 0.0, y: 0.0)
    private var smooth = CGSize.zero
    private var last: TimeInterval = 0
    private var users = 0

    func retain() {
        users += 1
        start()
    }

    func release() {
        users = max(users - 1, 0)
        if users == 0 { stop() }
    }

    private func start() {
        guard manager.isDeviceMotionAvailable, !manager.isDeviceMotionActive else { return }
        manager.deviceMotionUpdateInterval = 1.0 / 60
        manager.startDeviceMotionUpdates(to: .main) { [weak self] motion, _ in
            guard let self, let motion else { return }
            self.update(motion.rotationRate, at: motion.timestamp)
        }
    }

    private func update(_ rate: CMRotationRate, at time: TimeInterval) {
        let step = last == 0 ? 1.0 / 60 : min(time - last, 0.1)
        last = time
        let gain = max(TiltSettings.read(TiltSettings.sensitivity), 0.1)
        let decay = exp(-step / max(TiltSettings.read(TiltSettings.recenter), 0.1))
        let limit = 1 / gain        // no wind-up beyond full travel
        // y: turning left and right. z: rolling like a steering wheel. x: tipping forward and back.
        angle.x = min(max((angle.x + (rate.y - rate.z * 0.5) * step) * decay, -limit), limit)
        angle.y = min(max((angle.y + rate.x * step) * decay, -limit), limit)
        let target = CGSize(width: angle.x * gain, height: angle.y * gain)
        let alpha = 0.4 - 0.35 * CGFloat(TiltSettings.read(TiltSettings.smoothness))
        smooth.width += (target.width - smooth.width) * alpha
        smooth.height += (target.height - smooth.height) * alpha
        // Threshold in points of a 14-point layer: no redraw for changes too small to see.
        let threshold = CGFloat(TiltSettings.read(TiltSettings.threshold))
        if abs(smooth.width - amount.width) * 14 > threshold || abs(smooth.height - amount.height) * 14 > threshold {
            amount = smooth
        }
    }

    private func stop() {
        manager.stopDeviceMotionUpdates()
        angle = (0, 0)
        smooth = .zero
        amount = .zero
        last = 0
    }
}

struct TiltModifier: ViewModifier {
    let layer: TiltLayer
    let group: TiltGroup?       // nil: still (lyrics, queue)

    @ObservedObject private var sensor = TiltSensor.shared
    @AppStorage("tilt") private var enabled = true
    @AppStorage private var on: Bool
    @AppStorage private var distance: Double
    @AppStorage private var follows: Bool
    @AppStorage(TiltSettings.rotation.key) private var rotation = TiltSettings.rotation.value
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var scenePhase
    @State private var lowPower = ProcessInfo.processInfo.isLowPowerModeEnabled
    @State private var visible = false
    @State private var retained = false

    init(layer: TiltLayer, group: TiltGroup?) {
        self.layer = layer
        self.group = group
        let g = group ?? .full
        _on = AppStorage(wrappedValue: true, layer.key(g, "on"))
        _distance = AppStorage(wrappedValue: layer.amount(g), layer.key(g, "amount"))
        _follows = AppStorage(wrappedValue: layer.follows(g), layer.key(g, "follows"))
    }

    private var allowed: Bool { group != nil && on && enabled && !reduceMotion && !lowPower }

    func body(content: Content) -> some View {
        let points = allowed ? CGFloat(follows ? distance : -distance) : 0
        // Full-bleed layers are enlarged so the movement never shows their edges.
        let fullBleed = layer == .background || (layer == .cover && group == .full)
        let degrees = allowed && layer == .cover ? rotation : 0
        return content
            .scaleEffect(fullBleed ? 1 + abs(points) / 170 : 1)
            .rotation3DEffect(.degrees(Double(sensor.amount.width) * degrees), axis: (x: 0, y: 1, z: 0))
            .rotation3DEffect(.degrees(Double(-sensor.amount.height) * degrees), axis: (x: 1, y: 0, z: 0))
            .offset(x: sensor.amount.width * points, y: sensor.amount.height * points)
            .animation(.easeOut(duration: 0.1), value: sensor.amount.width)
            .animation(.easeOut(duration: 0.1), value: sensor.amount.height)
            .onAppear { visible = true; update() }
            .onDisappear { visible = false; update() }
            .onChange(of: allowed) { _ in update() }
            .onChange(of: scenePhase) { _ in update() }
            .onReceive(NotificationCenter.default.publisher(for: .NSProcessInfoPowerStateDidChange)
                .receive(on: RunLoop.main)) { _ in
                lowPower = ProcessInfo.processInfo.isLowPowerModeEnabled
            }
    }

    private func update() {
        let needed = visible && allowed && scenePhase != .background
        guard needed != retained else { return }
        retained = needed
        if needed { sensor.retain() } else { sensor.release() }
    }
}

// A band of light that slides across the cover as the phone turns.
struct Glint: View {
    let active: Bool
    @ObservedObject private var sensor = TiltSensor.shared
    @AppStorage("tilt") private var enabled = true
    @AppStorage(TiltSettings.glint.key) private var opacity = TiltSettings.glint.value
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        if active && enabled && !reduceMotion && opacity > 0 {
            let x = 0.5 - sensor.amount.width * 0.7
            let y = 0.5 - sensor.amount.height * 0.7
            LinearGradient(colors: [.clear, .white.opacity(opacity), .clear],
                           startPoint: UnitPoint(x: x - 0.45, y: y - 0.45),
                           endPoint: UnitPoint(x: x + 0.45, y: y + 0.45))
                .blendMode(.plusLighter)
                .allowsHitTesting(false)
        }
    }
}

extension View {
    func tilt(_ layer: TiltLayer, _ group: TiltGroup?) -> some View {
        modifier(TiltModifier(layer: layer, group: group))
    }
}
