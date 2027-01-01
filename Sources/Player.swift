import AVFoundation
import Combine
import MediaPlayer
import UIKit

enum RepeatMode: Int { case off, all, one }

final class PlaybackClock: ObservableObject {
    @Published var time: Double = 0
}

// Dos reproductores para poder fundir una canción con la siguiente.
private struct Deck {
    let node = AVAudioPlayerNode()
    var file: AVAudioFile? = nil
    var offset: Double = 0
    var token = 0          // invalida avisos de fin antiguos
}

@MainActor
final class Player: ObservableObject {
    static let frequencies: [Float] = [32, 64, 125, 250, 500, 1000, 2000, 4000, 8000, 16000]

    @Published private(set) var current: Track? = nil
    @Published private(set) var isPlaying = false
    @Published private(set) var duration: Double = 0
    @Published private(set) var queue: [String] = []
    @Published private(set) var index = 0
    @Published private(set) var shuffled = UserDefaults.standard.bool(forKey: "shuffle")
    @Published private(set) var repeatMode = RepeatMode(rawValue: UserDefaults.standard.integer(forKey: "repeat")) ?? .off
    @Published private(set) var gains: [Float] = Array(repeating: 0, count: 10)
    @Published private(set) var crossfade = UserDefaults.standard.double(forKey: "crossfade")
    @Published private(set) var rate = UserDefaults.standard.object(forKey: "rate") as? Double ?? 1
    @Published private(set) var pitch = UserDefaults.standard.double(forKey: "pitch")
    @Published private(set) var bass = UserDefaults.standard.double(forKey: "bass")
    @Published private(set) var space = UserDefaults.standard.double(forKey: "space")
    @Published private(set) var sleepUntil: Date? = nil
    @Published private(set) var sleepAtTrackEnd = false
    @Published private(set) var outputName = tr("Altavoz")

    let clock = PlaybackClock()

    private let library: Library
    private let engine = AVAudioEngine()
    private var decks = [Deck(), Deck()]
    private var active = 0
    private let deckMixer = AVAudioMixerNode()
    private let timePitch = AVAudioUnitTimePitch()
    private let eq = AVAudioUnitEQ(numberOfBands: 11)
    private let reverb = AVAudioUnitReverb()
    private var fadeStart: Date? = nil
    private var fadeLength: Double = 0
    private var originalQueue: [String] = []
    private var timer: Timer? = nil
    private var counted = false
    private var interrupted = false
    private var lastSessionSave = Date.distantPast

    init(library: Library) {
        self.library = library
        if let saved = UserDefaults.standard.array(forKey: "gains") as? [Double], saved.count == 10 {
            gains = saved.map { min(max(Float($0), -12), 12) }
        }
        rate = min(max(rate, 0.5), 1.5)
        pitch = min(max(pitch, -6), 6)
        bass = min(max(bass, 0), 12)
        space = min(max(space, 0), 60)
        crossfade = min(max(crossfade, 0), 12)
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
        applyEffects()
        try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .default)
        setupRemoteCommands()
        setupNotifications()
        refreshOutput()
        let ticker = Timer(timeInterval: 0.1, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.tick() }
        }
        RunLoop.main.add(ticker, forMode: .common)
        timer = ticker
    }

    // MARK: Cola

    var upcoming: [String] {
        index + 1 < queue.count ? Array(queue[(index + 1)...]) : []
    }

    func play(_ tracks: [Track], startAt start: Int = 0, shuffle: Bool? = nil) {
        guard tracks.indices.contains(start) else { return }
        if let shuffle { setShuffleFlag(shuffle) }
        originalQueue = tracks.map(\.id)
        if shuffled {
            var rest = originalQueue
            let first = rest.remove(at: start)
            queue = [first] + rest.shuffled()
            index = 0
        } else {
            queue = originalQueue
            index = start
        }
        load(autoplay: true)
    }

    func playShuffled(_ tracks: [Track]) {
        guard !tracks.isEmpty else { return }
        play(tracks, startAt: Int.random(in: 0..<tracks.count), shuffle: true)
    }

    func playNext(_ id: String) { insert([id], at: index + 1, next: true) }
    func addToQueue(_ id: String) { insert([id], at: queue.count) }
    func playNext(_ ids: [String]) { insert(ids, at: index + 1, next: true) }
    func addToQueue(_ ids: [String]) { insert(ids, at: queue.count) }

    private func insert(_ ids: [String], at position: Int, next: Bool = false) {
        if queue.isEmpty {
            let list = library.tracks(ids)
            if !list.isEmpty { play(list) }
            return
        }
        let insertion = min(position, queue.count)
        queue.insert(contentsOf: ids, at: insertion)
        // The unshuffled order follows the same intent: "next" goes after the current song,
        // "add to queue" goes to the end.
        if next, let currentID = current?.id, let spot = originalQueue.firstIndex(of: currentID) {
            originalQueue.insert(contentsOf: ids, at: spot + 1)
        } else {
            originalQueue.append(contentsOf: ids)
        }
        if !next {
            Toast.shared.show(ids.count == 1 ? tr("Añadida a la cola") : trf("%d añadidas a la cola", ids.count))
        } else {
            Toast.shared.show(tr("Sonará a continuación"))
        }
    }

    func setUpcoming(_ ids: [String]) {
        guard queue.indices.contains(index) else { return }
        queue = Array(queue[0...index]) + ids
        originalQueue = queue
    }

    func jump(to position: Int) {
        guard queue.indices.contains(position) else { return }
        index = position
        load(autoplay: true)
    }

    func next(automatic: Bool = false) {
        guard !queue.isEmpty else { return }
        if automatic && repeatMode == .one { load(autoplay: true); return }
        if index + 1 < queue.count {
            index += 1
            load(autoplay: true)
        } else if automatic && repeatMode == .off {
            // Al terminar la última pista, conserva la selección y se detiene.
            finishFade()
            stopDecks()
            engine.pause()
            isPlaying = false
            clock.time = duration
            updateNowPlaying()
            saveSession()
        } else {
            index = 0
            load(autoplay: true)
        }
    }

    func previous() {
        if clock.time > 3 || index == 0 {
            seek(0)
        } else {
            index -= 1
            load(autoplay: true)
        }
    }

    private func setShuffleFlag(_ value: Bool) {
        shuffled = value
        UserDefaults.standard.set(value, forKey: "shuffle")
    }

    func toggleShuffle() {
        setShuffleFlag(!shuffled)
        guard queue.indices.contains(index) else { return }
        let playing = queue[index]
        if shuffled {
            var rest = queue
            rest.remove(at: index)
            queue = [playing] + rest.shuffled()
            index = 0
        } else {
            queue = originalQueue
            index = queue.firstIndex(of: playing) ?? 0
        }
    }

    func cycleRepeat() {
        repeatMode = RepeatMode(rawValue: (repeatMode.rawValue + 1) % 3) ?? .off
        UserDefaults.standard.set(repeatMode.rawValue, forKey: "repeat")
    }

    // MARK: Sesión

    private func saveSession() {
        let defaults = UserDefaults.standard
        defaults.set(queue, forKey: "queue")
        defaults.set(originalQueue, forKey: "originalQueue")
        defaults.set(index, forKey: "index")
        defaults.set(clock.time, forKey: "time")
        lastSessionSave = Date()
    }

    func restoreSession() {
        guard current == nil else { return }
        let defaults = UserDefaults.standard
        let saved = defaults.stringArray(forKey: "queue") ?? []
        let savedIndex = defaults.integer(forKey: "index")
        guard saved.indices.contains(savedIndex) else { return }
        let playing = saved[savedIndex]
        let position = saved[..<savedIndex].reduce(into: 0) { count, id in
            if library.track(id) != nil { count += 1 }
        }
        let existing = saved.filter { library.track($0) != nil }
        guard existing.indices.contains(position), existing[position] == playing else { return }
        queue = existing
        originalQueue = (defaults.stringArray(forKey: "originalQueue") ?? existing).filter { library.track($0) != nil }
        index = position
        load(autoplay: false, startAt: defaults.double(forKey: "time"))
    }

    // MARK: Reproducción

    private func load(autoplay: Bool, startAt: Double = 0) {
        stopDecks()
        isPlaying = false
        var attempts = queue.count
        var found: (Track, AVAudioFile)? = nil
        while attempts > 0, queue.indices.contains(index) {
            if let opened = openFile(queue[index]) {
                found = opened
                break
            }
            index = (index + 1) % queue.count     // salta archivos dañados o borrados
            attempts -= 1
        }
        guard let opened = found else {
            clear()
            return
        }
        let track = opened.0
        let file = opened.1
        prepare(active, file: file)
        show(track, file: file)
        clock.time = min(max(startAt, 0), max(duration - 0.2, 0))
        if autoplay { resume() } else { updateNowPlaying() }
        saveSession()
    }

    private func openFile(_ id: String) -> (Track, AVAudioFile)? {
        guard let track = library.track(id),
              let file = try? AVAudioFile(forReading: library.url(for: track)),
              file.length > 0 else { return nil }
        return (track, file)
    }

    private func clear() {
        current = nil
        duration = 0
        clock.time = 0
        MPNowPlayingInfoCenter.default().nowPlayingInfo = nil
    }

    private func show(_ track: Track, file: AVAudioFile) {
        current = track
        duration = Double(file.length) / file.processingFormat.sampleRate
        counted = false
    }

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
        guard decks[slot].token == token, slot == active, isPlaying, engine.isRunning else { return }
        if sleepAtTrackEnd {
            sleepAtTrackEnd = false
            if index + 1 < queue.count { index += 1 }
            load(autoplay: false)
            return
        }
        next(automatic: true)
    }

    func toggle() { isPlaying ? pause() : resume() }

    func resume() {
        guard decks[active].file != nil else { return }
        do {
            try AVAudioSession.sharedInstance().setActive(true)
            if !engine.isRunning { try engine.start() }
        } catch {
            isPlaying = false
            return
        }
        if clock.time >= duration - 0.05 { clock.time = 0 }
        guard schedule(active, from: clock.time) else { return }
        decks[active].node.volume = 1
        decks[active].node.play()
        isPlaying = true
        updateNowPlaying()
    }

    func pause() {
        guard isPlaying else { return }
        updateTime()
        finishFade()
        decks[active].token += 1
        decks[active].node.stop()
        engine.pause()
        isPlaying = false
        updateNowPlaying()
        saveSession()
    }

    func seek(_ target: Double) {
        finishFade()
        let wasPlaying = isPlaying
        decks[active].token += 1
        decks[active].node.stop()
        isPlaying = false
        clock.time = min(max(target, 0), max(duration - 0.2, 0))
        if wasPlaying { resume() } else { updateNowPlaying() }
    }

    // Vuelve a leer los datos de la canción actual después de editarla.
    func refreshCurrent() {
        guard let id = current?.id, let track = library.track(id) else { return }
        current = track
        updateNowPlaying()
    }

    func removeFromLibrary(_ list: [Track]) {
        let ids = Set(list.map(\.id))
        if let id = current?.id, ids.contains(id) {
            stopDecks()
            engine.stop()
            isPlaying = false
            queue = []
            originalQueue = []
            index = 0
            clear()
        } else {
            finishFade()
            let playing = current?.id
            queue.removeAll { ids.contains($0) }
            originalQueue.removeAll { ids.contains($0) }
            index = queue.firstIndex { $0 == playing } ?? 0
        }
        library.delete(list)
        saveSession()
    }

    private func stopDecks() {
        fadeStart = nil
        for i in decks.indices {
            decks[i].token += 1
            decks[i].node.stop()
            decks[i].node.volume = 1
        }
    }

    private func updateTime() {
        let deck = decks[active]
        guard isPlaying, let nodeTime = deck.node.lastRenderTime,
              let playerTime = deck.node.playerTime(forNodeTime: nodeTime) else { return }
        let elapsed = max(Double(playerTime.sampleTime) / playerTime.sampleRate, 0)
        clock.time = min(deck.offset + elapsed, duration)
    }

    private func tick() {
        if let end = sleepUntil, Date() >= end {
            sleepUntil = nil
            pause()
        }
        guard isPlaying, engine.isRunning else { return }
        updateTime()
        if !counted, clock.time >= min(20, duration * 0.5), let id = current?.id {
            counted = true
            library.registerPlay(id)
            saveSession()
        }
        // Guarda la posición periódicamente para reducir la pérdida si iOS cierra la app.
        if Date().timeIntervalSince(lastSessionSave) >= 5 { saveSession() }
        if fadeStart == nil { startFadeIfNeeded() } else { stepFade() }
    }

    // MARK: Fundido entre canciones

    private func startFadeIfNeeded() {
        let remaining = duration - clock.time
        guard crossfade > 0, repeatMode != .one, !sleepAtTrackEnd, queue.count > 1,
              duration > crossfade * 2, remaining <= crossfade, remaining > 0.3 else { return }
        let nextIndex: Int
        if index + 1 < queue.count {
            nextIndex = index + 1
        } else if repeatMode == .all {
            nextIndex = 0
        } else {
            return
        }
        guard let opened = openFile(queue[nextIndex]) else { return }
        let track = opened.0
        let file = opened.1
        let incomingDuration = Double(file.length) / file.processingFormat.sampleRate
        // Evita iniciar un fundido que no pueda completarse antes de acabar la pista entrante.
        guard incomingDuration > crossfade else { return }
        let incoming = 1 - active
        prepare(incoming, file: file)
        guard schedule(incoming, from: 0) else { return }
        decks[incoming].node.volume = 0
        decks[incoming].node.play()
        fadeStart = Date()
        fadeLength = remaining / max(rate, 0.5)
        active = incoming
        index = nextIndex
        show(track, file: file)
        clock.time = 0
        updateNowPlaying()
    }

    private func stepFade() {
        guard let fadeStart else { return }
        let progress = min(Date().timeIntervalSince(fadeStart) / fadeLength, 1)
        decks[active].node.volume = Float(sin(progress * Double.pi / 2))
        decks[1 - active].node.volume = Float(cos(progress * Double.pi / 2))
        if progress >= 1 { finishFade() }
    }

    private func finishFade() {
        guard fadeStart != nil else { return }
        fadeStart = nil
        let old = 1 - active
        decks[old].token += 1
        decks[old].node.stop()
        decks[active].node.volume = 1
    }

    // MARK: Audio Lab

    private func applyEffects() {
        for (i, band) in eq.bands.enumerated() {
            if i < Player.frequencies.count {
                band.filterType = .parametric
                band.frequency = Player.frequencies[i]
                band.bandwidth = 1
                band.gain = gains[i]
            } else {
                band.filterType = .lowShelf
                band.frequency = 110
                band.gain = Float(bass)
            }
            band.bypass = false
        }
        // Baja el volumen general para que las subidas no saturen.
        let boost = max(gains.max() ?? 0, Float(bass), 0)
        eq.globalGain = -boost / 2
        timePitch.rate = Float(rate)
        timePitch.pitch = Float(pitch * 100)
        timePitch.bypass = rate == 1 && pitch == 0
        reverb.wetDryMix = Float(space)
        reverb.bypass = space == 0
    }

    func setGain(_ value: Float, band: Int) {
        guard gains.indices.contains(band) else { return }
        gains[band] = min(max(value, -12), 12)
        UserDefaults.standard.set(gains.map { Double($0) }, forKey: "gains")
        applyEffects()
    }

    func setEqualizer(_ values: [Float]) {
        guard values.count == Player.frequencies.count else { return }
        gains = values.map { min(max($0, -12), 12) }
        UserDefaults.standard.set(gains.map { Double($0) }, forKey: "gains")
        applyEffects()
    }

    func setRate(_ value: Double) {
        rate = min(max(value, 0.5), 1.5)
        UserDefaults.standard.set(rate, forKey: "rate")
        applyEffects()
        updateNowPlaying()
    }

    func setPitch(_ value: Double) {
        pitch = min(max(value, -6), 6)
        UserDefaults.standard.set(pitch, forKey: "pitch")
        applyEffects()
    }

    func setBass(_ value: Double) {
        bass = min(max(value, 0), 12)
        UserDefaults.standard.set(bass, forKey: "bass")
        applyEffects()
    }

    func setSpace(_ value: Double) {
        space = min(max(value, 0), 60)
        UserDefaults.standard.set(space, forKey: "space")
        applyEffects()
    }

    func setCrossfade(_ value: Double) {
        crossfade = min(max(value, 0), 12)
        UserDefaults.standard.set(crossfade, forKey: "crossfade")
    }

    func setSleepTimer(minutes: Int) {
        sleepAtTrackEnd = false
        sleepUntil = minutes > 0 ? Date().addingTimeInterval(Double(minutes) * 60) : nil
    }

    func sleepAfterTrack() {
        sleepUntil = nil
        sleepAtTrackEnd = true
        finishFade()
    }

    // MARK: Sistema

    private func refreshOutput() {
        let port = AVAudioSession.sharedInstance().currentRoute.outputs.first
        if port == nil || port?.portType == .builtInSpeaker || port?.portType == .builtInReceiver {
            outputName = tr("Altavoz")
        } else {
            outputName = port?.portName ?? tr("Altavoz")
        }
    }

    private func setupNotifications() {
        let center = NotificationCenter.default
        center.addObserver(forName: AVAudioSession.interruptionNotification, object: nil, queue: .main) { [weak self] note in
            let type = (note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt)
                .flatMap { AVAudioSession.InterruptionType(rawValue: $0) }
            let options = AVAudioSession.InterruptionOptions(
                rawValue: note.userInfo?[AVAudioSessionInterruptionOptionKey] as? UInt ?? 0)
            Task { @MainActor in
                guard let self else { return }
                if type == .began && self.isPlaying {
                    self.pause()
                    self.interrupted = true
                } else if type == .ended && self.interrupted {
                    self.interrupted = false
                    if options.contains(.shouldResume) { self.resume() }
                }
            }
        }
        center.addObserver(forName: AVAudioSession.routeChangeNotification, object: nil, queue: .main) { [weak self] note in
            let raw = note.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt ?? 0
            let lost = AVAudioSession.RouteChangeReason(rawValue: raw) == .oldDeviceUnavailable
            Task { @MainActor in
                self?.refreshOutput()
                if lost { self?.pause() }     // se desconectaron los audífonos
            }
        }
        center.addObserver(forName: .AVAudioEngineConfigurationChange, object: engine, queue: .main) { [weak self] _ in
            Task { @MainActor in
                guard let self, self.isPlaying, !self.engine.isRunning else { return }
                self.finishFade()
                self.isPlaying = false
                self.resume()
            }
        }
    }

    private func setupRemoteCommands() {
        let c = MPRemoteCommandCenter.shared()
        func on(_ command: MPRemoteCommand, _ action: @escaping @MainActor (Player) -> Void) {
            command.addTarget { [weak self] _ in
                Task { @MainActor in if let self { action(self) } }
                return .success
            }
        }
        on(c.playCommand) { $0.resume() }
        on(c.pauseCommand) { $0.pause() }
        on(c.togglePlayPauseCommand) { $0.toggle() }
        on(c.nextTrackCommand) { $0.next() }
        on(c.previousTrackCommand) { $0.previous() }
        c.changePlaybackPositionCommand.addTarget { [weak self] event in
            guard let event = event as? MPChangePlaybackPositionCommandEvent else { return .commandFailed }
            let target = event.positionTime
            Task { @MainActor in self?.seek(target) }
            return .success
        }
    }

    private func updateNowPlaying() {
        guard let current else { return }
        var info: [String: Any] = [
            MPMediaItemPropertyTitle: current.title,
            MPMediaItemPropertyArtist: current.artist,
            MPMediaItemPropertyAlbumTitle: current.album,
            MPMediaItemPropertyPlaybackDuration: duration,
            MPNowPlayingInfoPropertyElapsedPlaybackTime: clock.time,
            MPNowPlayingInfoPropertyPlaybackRate: isPlaying ? rate : 0.0
        ]
        if let image = library.artwork(for: current.id) {
            info[MPMediaItemPropertyArtwork] = makeArtwork(image)
        }
        MPNowPlayingInfoCenter.default().nowPlayingInfo = info
    }
}

// Fuera del actor principal: el sistema llama a este bloque desde otro hilo.
private func makeArtwork(_ image: UIImage) -> MPMediaItemArtwork {
    MPMediaItemArtwork(boundsSize: image.size) { _ in image }
}
