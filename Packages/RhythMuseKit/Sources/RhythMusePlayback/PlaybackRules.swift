import Foundation

public enum Crossfade {
    // Time to start blending into the next song. Short songs and the last instant are left alone.
    public static func shouldStart(crossfade: Double, duration: Double, time: Double) -> Bool {
        let remaining = duration - time
        return crossfade > 0 && duration > crossfade * 2 && remaining <= crossfade && remaining > 0.3
    }

    // Equal-power curve: how loud each side is at a point from 0 to 1.
    public static func volumes(at progress: Double) -> (incoming: Float, outgoing: Float) {
        (Float(sin(progress * Double.pi / 2)), Float(cos(progress * Double.pi / 2)))
    }
}

// A call or alarm pauses the music; it comes back only if it was playing and iOS says so.
public struct Interruption {
    private var pending = false

    public init() {}

    // True when playback has to be paused.
    public mutating func began(wasPlaying: Bool) -> Bool {
        if wasPlaying { pending = true }
        return wasPlaying
    }

    // True when playback has to be resumed.
    public mutating func ended(shouldResume: Bool) -> Bool {
        let resume = pending && shouldResume
        pending = false
        return resume
    }
}
