import AVFoundation
import Foundation

public extension AVAudioFile {
    var seconds: Double { Double(length) / processingFormat.sampleRate }
}

// Dos reproductores para poder fundir una canción con la siguiente.
private struct Deck {
    let node = AVAudioPlayerNode()
    var file: AVAudioFile? = nil
    var offset: Double = 0
    var token = 0          // invalida avisos de fin antiguos
}

// The audio graph: two decks into a mixer, then speed and pitch, equalizer and reverb.
// It knows nothing about queues or the library.
@MainActor
public final class AudioEngine {
    // The playing song reached its end.
    public var onFinished: (() -> Void)?
    // iOS rebuilt the audio hardware setup.
    public var onConfigurationChange: (() -> Void)?

    let engine = AVAudioEngine()
    private var decks = [Deck(), Deck()]
    private var active = 0
    private let deckMixer = AVAudioMixerNode()
    private let timePitch = AVAudioUnitTimePitch()
    private let eq = AVAudioUnitEQ(numberOfBands: 11)
    private let reverb = AVAudioUnitReverb()
    private var fadeStart: Date? = nil
    private var fadeLength: Double = 0

    public convenience init() {
        self.init(offline: nil)
    }

    // With a format, renders to memory instead of a device (used by the tests).
    init(offline: AVAudioFormat?) {
        if let offline {
            try? engine.enableManualRenderingMode(.offline, format: offline, maximumFrameCount: 4096)
        }
        engine.attach(deckMixer)
        engine.attach(timePitch)
        engine.attach(eq)
        engine.attach(reverb)
        for deck in decks { engine.attach(deck.node) }
        let format = AVAudioFormat(standardFormatWithSampleRate: 44100, channels: 2)
        engine.connect(deckMixer, to: timePitch, format: format)
        engine.connect(timePitch, to: eq, format: format)
        engine.connect(eq, to: reverb, format: format)
        engine.connect(reverb, to: engine.mainMixerNode, format: format)
        reverb.loadFactoryPreset(.mediumHall)
        NotificationCenter.default.addObserver(forName: .AVAudioEngineConfigurationChange, object: engine,
                                               queue: .main) { [weak self] _ in
            Task { @MainActor in self?.onConfigurationChange?() }
        }
    }

    public var isRunning: Bool { engine.isRunning }
    public var hasFile: Bool { decks[active].file != nil }
    public var isFading: Bool { fadeStart != nil }

    public func apply(_ settings: AudioSettings) {
        for (i, band) in eq.bands.enumerated() {
            if i < AudioSettings.frequencies.count {
                band.filterType = .parametric
                band.frequency = AudioSettings.frequencies[i]
                band.bandwidth = 1
                band.gain = settings.gains[i]
            } else {
                band.filterType = .lowShelf
                band.frequency = 110
                band.gain = Float(settings.bass)
            }
            band.bypass = false
        }
        // Baja el volumen general para que las subidas no saturen.
        let boost = max(settings.gains.max() ?? 0, Float(settings.bass), 0)
        eq.globalGain = -boost / 2
        timePitch.rate = Float(settings.rate)
        timePitch.pitch = Float(settings.pitch * 100)
        timePitch.bypass = settings.rate == 1 && settings.pitch == 0
        reverb.wetDryMix = Float(settings.space)
        reverb.bypass = settings.space == 0
    }

    public func start() throws {
        if !engine.isRunning { try engine.start() }
    }

    public func pause() { engine.pause() }
    public func stop() { engine.stop() }

    // Puts a song in the active deck, ready to play.
    public func load(_ file: AVAudioFile) {
        prepare(active, file: file)
    }

    // Plays the active deck from a point in seconds.
    public func play(from seconds: Double) -> Bool {
        guard schedule(active, from: seconds) else { return false }
        decks[active].node.volume = 1
        decks[active].node.play()
        return true
    }

    // Silences the active deck; its end will not be reported.
    public func cancel() {
        decks[active].token += 1
        decks[active].node.stop()
    }

    public func stopDecks() {
        fadeStart = nil
        for i in decks.indices {
            decks[i].token += 1
            decks[i].node.stop()
            decks[i].node.volume = 1
        }
    }

    // Seconds of the song that have been heard, or nil when nothing is rendering.
    public var position: Double? {
        let deck = decks[active]
        guard let nodeTime = deck.node.lastRenderTime,
              let playerTime = deck.node.playerTime(forNodeTime: nodeTime) else { return nil }
        return deck.offset + max(Double(playerTime.sampleTime) / playerTime.sampleRate, 0)
    }

    // MARK: Fundido entre canciones

    // Starts the next song silently on the other deck, which becomes the active one.
    public func crossfade(to file: AVAudioFile, length: Double, now: Date = Date()) -> Bool {
        let incoming = 1 - active
        prepare(incoming, file: file)
        guard schedule(incoming, from: 0) else { return false }
        decks[incoming].node.volume = 0
        decks[incoming].node.play()
        fadeStart = now
        fadeLength = length
        active = incoming
        return true
    }

    public func stepFade(now: Date = Date()) {
        guard let fadeStart else { return }
        let progress = min(now.timeIntervalSince(fadeStart) / fadeLength, 1)
        let volume = Crossfade.volumes(at: progress)
        decks[active].node.volume = volume.incoming
        decks[1 - active].node.volume = volume.outgoing
        if progress >= 1 { finishFade() }
    }

    public func finishFade() {
        guard fadeStart != nil else { return }
        fadeStart = nil
        let old = 1 - active
        decks[old].token += 1
        decks[old].node.stop()
        decks[active].node.volume = 1
    }

    // MARK: Decks

    private func prepare(_ slot: Int, file: AVAudioFile) {
        let node = decks[slot].node
        node.stop()
        engine.disconnectNodeOutput(node)
        engine.connect(node, to: deckMixer, fromBus: 0, toBus: slot, format: file.processingFormat)
        decks[slot].file = file
        decks[slot].offset = 0
        node.volume = 1
    }

    private func schedule(_ slot: Int, from seconds: Double) -> Bool {
        guard let file = decks[slot].file else { return false }
        let sampleRate = file.processingFormat.sampleRate
        var frame = AVAudioFramePosition(max(seconds, 0) * sampleRate)
        if frame >= file.length { frame = 0 }
        decks[slot].token += 1
        let token = decks[slot].token
        let node = decks[slot].node
        node.stop()
        decks[slot].offset = Double(frame) / sampleRate
        node.scheduleSegment(file, startingFrame: frame,
                             frameCount: AVAudioFrameCount(file.length - frame), at: nil,
                             completionCallbackType: .dataPlayedBack) { [weak self] _ in
            Task { @MainActor in self?.deckFinished(slot, token: token) }
        }
        return true
    }

    private func deckFinished(_ slot: Int, token: Int) {
        guard decks[slot].token == token, slot == active else { return }
        onFinished?()
    }
}
