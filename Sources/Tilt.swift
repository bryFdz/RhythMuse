import CoreMotion
import SwiftUI

// Small parallax driven by the phone's tilt. Only the layer it is applied to is redrawn,
// and the sensor runs only while that layer is on screen.
final class TiltSensor: ObservableObject {
    @Published private(set) var offset = CGSize.zero
    private let manager = CMMotionManager()
    private var baseline: (x: Double, y: Double)? = nil

    func start() {
        guard manager.isDeviceMotionAvailable, !manager.isDeviceMotionActive else { return }
        manager.deviceMotionUpdateInterval = 1.0 / 30
        manager.startDeviceMotionUpdates(to: .main) { [weak self] motion, _ in
            guard let self, let gravity = motion?.gravity else { return }
            var base = self.baseline ?? (gravity.x, gravity.y)
            // The resting position follows slowly, so any way of holding the phone ends up centred.
            base.x += (gravity.x - base.x) * 0.02
            base.y += (gravity.y - base.y) * 0.02
            self.baseline = base
            let limit: CGFloat = 12
            let target = CGSize(width: min(max(CGFloat(gravity.x - base.x) * 45, -limit), limit),
                                height: min(max(CGFloat(base.y - gravity.y) * 45, -limit), limit))
            // Skip tiny changes: no redraw while the phone is still.
            if abs(target.width - self.offset.width) > 0.4 || abs(target.height - self.offset.height) > 0.4 {
                self.offset = target
            }
        }
    }

    func stop() {
        manager.stopDeviceMotionUpdates()
        baseline = nil
        offset = .zero
    }
}

struct TiltModifier: ViewModifier {
    @StateObject private var sensor = TiltSensor()
    @AppStorage("tilt") private var enabled = true
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var scenePhase
    var scale: CGFloat = 1

    private var allowed: Bool {
        enabled && !reduceMotion && !ProcessInfo.processInfo.isLowPowerModeEnabled
    }

    func body(content: Content) -> some View {
        content
            .scaleEffect(allowed ? scale : 1)
            .offset(sensor.offset)
            .animation(.linear(duration: 0.08), value: sensor.offset.width)
            .animation(.linear(duration: 0.08), value: sensor.offset.height)
            .onAppear { if allowed { sensor.start() } }
            .onDisappear { sensor.stop() }
            .onChange(of: scenePhase) { phase in
                if phase == .active && allowed { sensor.start() } else { sensor.stop() }
            }
    }
}

extension View {
    // `scale` enlarges full-bleed images so the movement never shows their edges.
    func tilt(scale: CGFloat = 1) -> some View { modifier(TiltModifier(scale: scale)) }
}
