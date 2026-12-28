import Combine
import CoreMotion
import SwiftUI

// One shared motion sensor, so every layer moves in the same frame.
// It runs only while at least one layer is on screen.
final class TiltSensor: ObservableObject {
    static let shared = TiltSensor()
    static let depth: CGFloat = 14      // points the background moves at full tilt

    // -1...1 on each axis, pointing toward the side the phone is tilted to.
    @Published private(set) var amount = CGSize.zero

    private let manager = CMMotionManager()
    private var baseline: (x: Double, y: Double)? = nil
    private var smooth = CGSize.zero
    private var users = 0

    // Smallest change, in points of the background layer, that causes a redraw.
    private let threshold: CGFloat = 0.6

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
            guard let self, let gravity = motion?.gravity else { return }
            var base = self.baseline ?? (gravity.x, gravity.y)
            // The resting position follows slowly, so any way of holding the phone ends up centred.
            base.x += (gravity.x - base.x) * 0.01
            base.y += (gravity.y - base.y) * 0.01
            self.baseline = base
            let x = min(max(CGFloat(gravity.x - base.x) * 3.5, -1), 1)
            let y = min(max(CGFloat(base.y - gravity.y) * 3.5, -1), 1)
            // Low-pass filter: removes hand tremor without adding visible lag.
            self.smooth.width += (x - self.smooth.width) * 0.16
            self.smooth.height += (y - self.smooth.height) * 0.16
            let points = TiltSensor.depth
            if abs(self.smooth.width - self.amount.width) * points > self.threshold
                || abs(self.smooth.height - self.amount.height) * points > self.threshold {
                self.amount = self.smooth
            }
        }
    }

    private func stop() {
        manager.stopDeviceMotionUpdates()
        baseline = nil
        smooth = .zero
        amount = .zero
    }
}

struct TiltModifier: ViewModifier {
    // Points moved at full tilt. Positive follows the phone, negative goes the other way.
    let distance: CGFloat
    var scale: CGFloat = 1

    @ObservedObject private var sensor = TiltSensor.shared
    @AppStorage("tilt") private var enabled = true
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var scenePhase
    @State private var lowPower = ProcessInfo.processInfo.isLowPowerModeEnabled
    @State private var visible = false
    @State private var retained = false

    private var allowed: Bool { distance != 0 && enabled && !reduceMotion && !lowPower }

    func body(content: Content) -> some View {
        content
            .scaleEffect(allowed ? scale : 1)
            .offset(x: allowed ? sensor.amount.width * distance : 0,
                    y: allowed ? sensor.amount.height * distance : 0)
            .animation(.easeOut(duration: 0.12), value: sensor.amount.width)
            .animation(.easeOut(duration: 0.12), value: sensor.amount.height)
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

extension View {
    // `scale` enlarges full-bleed layers so the movement never shows their edges.
    func tilt(_ distance: CGFloat, scale: CGFloat = 1) -> some View {
        modifier(TiltModifier(distance: distance, scale: scale))
    }
}
