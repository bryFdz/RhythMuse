import AVFoundation
import Foundation
import Testing
@testable import RhythMusePlayback

private func freshDefaults() -> UserDefaults {
    let name = UUID().uuidString
    let defaults = UserDefaults(suiteName: name)!
    defaults.removePersistentDomain(forName: name)
    return defaults
}

@Test func savedAudioValuesStayInsideTheirRanges() {
    let defaults = freshDefaults()
    defaults.set([40.0, -40, 0, 0, 0, 0, 0, 0, 0, 3], forKey: "gains")
    defaults.set(9.0, forKey: "rate")
    defaults.set(-20.0, forKey: "pitch")
    defaults.set(99.0, forKey: "bass")
    defaults.set(99.0, forKey: "space")
    defaults.set(99.0, forKey: "crossfade")
    let settings = AudioSettings(saved: defaults)
    #expect(settings.gains == [12, -12, 0, 0, 0, 0, 0, 0, 0, 3])
    #expect(settings.rate == 1.5)
    #expect(settings.pitch == -6)
    #expect(settings.bass == 12)
    #expect(settings.space == 60)
    #expect(settings.crossfade == 12)
}

@Test func changesAreSavedAndReadBack() {
    let defaults = freshDefaults()
    var settings = AudioSettings(saved: defaults)
    #expect(settings == AudioSettings())
    settings.setGain(6, band: 2, saving: defaults)
    settings.setGain(6, band: 99, saving: defaults)
    settings.setEqualizer([1, 2], saving: defaults)
    settings.setRate(0.8, saving: defaults)
    settings.setCrossfade(4, saving: defaults)
    #expect(AudioSettings(saved: defaults) == settings)
    #expect(settings.gains[2] == 6)
}

@Test func theFadeStartsOnlyNearTheEndOfLongSongs() {
    #expect(Crossfade.shouldStart(crossfade: 5, duration: 100, time: 96))
    #expect(!Crossfade.shouldStart(crossfade: 5, duration: 100, time: 90))
    #expect(!Crossfade.shouldStart(crossfade: 5, duration: 100, time: 99.9))
    #expect(!Crossfade.shouldStart(crossfade: 0, duration: 100, time: 96))
    #expect(!Crossfade.shouldStart(crossfade: 5, duration: 9, time: 6))
    #expect(Crossfade.volumes(at: 0).outgoing == 1)
    #expect(Crossfade.volumes(at: 1).incoming == 1)
}

@Test func musicReturnsAfterACallOnlyIfItWasPlaying() {
    var call = Interruption()
    let idle = call.began(wasPlaying: false)
    let resumeIdle = call.ended(shouldResume: true)
    #expect(!idle && !resumeIdle)
    let pause = call.began(wasPlaying: true)
    let resume = call.ended(shouldResume: true)
    #expect(pause && resume)
    _ = call.began(wasPlaying: true)
    let refused = call.ended(shouldResume: false)
    let later = call.ended(shouldResume: true)
    #expect(!refused && !later)
}

// One second of a 440 Hz tone in a temporary file.
private func tone() throws -> AVAudioFile {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".caf")
    let format = AVAudioFormat(standardFormatWithSampleRate: 44100, channels: 2)!
    let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 44100)!
    buffer.frameLength = 44100
    for channel in 0..<2 {
        for frame in 0..<44100 {
            buffer.floatChannelData![channel][frame] = Float(sin(Double(frame) * 2 * Double.pi * 440 / 44100)) * 0.5
        }
    }
    do {
        let writer = try AVAudioFile(forWriting: url, settings: format.settings)
        try writer.write(from: buffer)
    }
    return try AVAudioFile(forReading: url)
}

// Renders a few blocks and returns the loudest sample.
@MainActor
private func render(_ audio: AudioEngine, blocks: Int) throws -> Float {
    let buffer = AVAudioPCMBuffer(pcmFormat: audio.engine.manualRenderingFormat, frameCapacity: 4096)!
    var peak: Float = 0
    for _ in 0..<blocks {
        _ = try audio.engine.renderOffline(4096, to: buffer)
        for frame in 0..<Int(buffer.frameLength) { peak = max(peak, abs(buffer.floatChannelData![0][frame])) }
    }
    return peak
}

@MainActor
@Test func theEngineSoundsAndCrossfades() throws {
    let audio = AudioEngine(offline: AVAudioFormat(standardFormatWithSampleRate: 44100, channels: 2)!)
    audio.apply(AudioSettings())
    let file = try tone()
    #expect(!audio.hasFile)
    #expect(file.seconds == 1)
    audio.load(file)
    try audio.start()
    #expect(audio.play(from: 0))
    let first = try render(audio, blocks: 4)
    #expect(first > 0.1)
    #expect((audio.position ?? 0) > 0)

    let start = Date()
    let second = try tone()
    #expect(audio.crossfade(to: second, length: 2, now: start))
    #expect(audio.isFading)
    audio.stepFade(now: start.addingTimeInterval(1))
    #expect(audio.isFading)
    audio.stepFade(now: start.addingTimeInterval(3))
    #expect(!audio.isFading)
    let after = try render(audio, blocks: 4)
    #expect(after > 0.1)

    audio.stopDecks()
    audio.stop()
    #expect(!audio.isRunning)
}
