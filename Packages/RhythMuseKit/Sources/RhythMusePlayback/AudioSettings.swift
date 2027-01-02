import Foundation

// The Audio Lab values, kept inside the ranges the screen allows and saved in the same keys as before.
public struct AudioSettings: Equatable {
    public static let frequencies: [Float] = [32, 64, 125, 250, 500, 1000, 2000, 4000, 8000, 16000]

    public private(set) var gains: [Float] = Array(repeating: 0, count: 10)
    public private(set) var crossfade: Double = 0
    public private(set) var rate: Double = 1
    public private(set) var pitch: Double = 0
    public private(set) var bass: Double = 0
    public private(set) var space: Double = 0

    public init() {}

    public init(saved defaults: UserDefaults) {
        if let saved = defaults.array(forKey: "gains") as? [Double], saved.count == 10 {
            gains = saved.map { Self.clampGain(Float($0)) }
        }
        rate = Self.clamp(defaults.object(forKey: "rate") as? Double ?? 1, 0.5, 1.5)
        pitch = Self.clamp(defaults.double(forKey: "pitch"), -6, 6)
        bass = Self.clamp(defaults.double(forKey: "bass"), 0, 12)
        space = Self.clamp(defaults.double(forKey: "space"), 0, 60)
        crossfade = Self.clamp(defaults.double(forKey: "crossfade"), 0, 12)
    }

    public mutating func setGain(_ value: Float, band: Int, saving defaults: UserDefaults) {
        guard gains.indices.contains(band) else { return }
        gains[band] = Self.clampGain(value)
        saveGains(defaults)
    }

    public mutating func setEqualizer(_ values: [Float], saving defaults: UserDefaults) {
        guard values.count == Self.frequencies.count else { return }
        gains = values.map(Self.clampGain)
        saveGains(defaults)
    }

    public mutating func setRate(_ value: Double, saving defaults: UserDefaults) {
        rate = Self.clamp(value, 0.5, 1.5)
        defaults.set(rate, forKey: "rate")
    }

    public mutating func setPitch(_ value: Double, saving defaults: UserDefaults) {
        pitch = Self.clamp(value, -6, 6)
        defaults.set(pitch, forKey: "pitch")
    }

    public mutating func setBass(_ value: Double, saving defaults: UserDefaults) {
        bass = Self.clamp(value, 0, 12)
        defaults.set(bass, forKey: "bass")
    }

    public mutating func setSpace(_ value: Double, saving defaults: UserDefaults) {
        space = Self.clamp(value, 0, 60)
        defaults.set(space, forKey: "space")
    }

    public mutating func setCrossfade(_ value: Double, saving defaults: UserDefaults) {
        crossfade = Self.clamp(value, 0, 12)
        defaults.set(crossfade, forKey: "crossfade")
    }

    private func saveGains(_ defaults: UserDefaults) {
        defaults.set(gains.map { Double($0) }, forKey: "gains")
    }

    private static func clampGain(_ value: Float) -> Float { min(max(value, -12), 12) }
    private static func clamp(_ value: Double, _ low: Double, _ high: Double) -> Double { min(max(value, low), high) }
}
