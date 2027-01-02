import AVFoundation
import Combine
import RhythMuseCore
import RhythMusePlayback
import UIKit

final class PlaybackClock: ObservableObject {
    @Published var time: Double = 0
}

// The queue, the saved session and what the screens see. The sound itself is in RhythMusePlayback.
@MainActor
final class Player: ObservableObject {
    static var frequencies: [Float] { AudioSettings.frequencies }

    @Published private(set) var current: Track? = nil
    @Published private(set) var isPlaying = false
    @Published private(set) var duration: Double = 0
    @Published private(set) var line = PlaybackQueue(shuffled: UserDefaults.standard.bool(forKey: "shuffle"))
    @Published private(set) var repeatMode = RepeatMode(rawValue: UserDefaults.standard.integer(forKey: "repeat")) ?? .off
    @Published private(set) var settings = AudioSettings(saved: .standard)
    @Published private(set) var sleepUntil: Date? = nil
    @Published private(set) var sleepAtTrackEnd = false
    @Published private(set) var outputName = tr("Altavoz")

    let clock = PlaybackClock()

    var gains: [Float] { settings.gains }
    var crossfade: Double { settings.crossfade }
    var rate: Double { settings.rate }
    var pitch: Double { settings.pitch }
    var bass: Double { settings.bass }
    var space: Double { settings.space }

    private let library: Library
    private let audio = AudioEngine()
    private let system = SystemAudio()
    private var timer: Timer? = nil
    private var counted = false
    private var interruption = Interruption()
    private var lastSessionSave = Date.distantPast

    init(library: Library) {
        self.library = library
        audio.apply(settings)
        audio.onFinished = { [weak self] in self?.songFinished() }
        audio.onConfigurationChange = { [weak self] in self?.recover() }
        system.start { [weak self] event in self?.handle(event) }
        refreshOutput()
        let ticker = Timer(timeInterval: 0.1, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.tick() }
        }
        RunLoop.main.add(ticker, forMode: .common)
        timer = ticker
    }

    // MARK: Cola

    var queue: [String] { line.items }
    var index: Int { line.index }
    var shuffled: Bool { line.shuffled }
    var upcoming: [String] { line.upcoming }

    func play(_ tracks: [Track], startAt start: Int = 0, shuffle: Bool? = nil) {
        guard tracks.indices.contains(start) else { return }
        line.start(tracks.map(\.id), at: start, shuffle: shuffle)
        if let shuffle { UserDefaults.standard.set(shuffle, forKey: "shuffle") }
        load(autoplay: true)
    }

    func playShuffled(_ tracks: [Track]) {
        guard !tracks.isEmpty else { return }
        play(tracks, startAt: Int.random(in: 0..<tracks.count), shuffle: true)
    }

    func playNext(_ id: String) { insert([id], next: true) }
    func addToQueue(_ id: String) { insert([id], next: false) }
    func playNext(_ ids: [String]) { insert(ids, next: true) }
    func addToQueue(_ ids: [String]) { insert(ids, next: false) }

    private func insert(_ ids: [String], next: Bool) {
        if line.isEmpty {
            let list = library.tracks(ids)
            if !list.isEmpty { play(list) }
            return
        }
        line.insert(ids, next: next)
        if !next {
            Toast.shared.show(ids.count == 1 ? tr("Añadida a la cola") : trf("%d añadidas a la cola", ids.count))
        } else {
            Toast.shared.show(tr("Sonará a continuación"))
        }
    }

    func setUpcoming(_ ids: [String]) { line.setUpcoming(ids) }

    func jump(to position: Int) {
        if line.jump(to: position) { load(autoplay: true) }
    }

    func next(automatic: Bool = false) {
        guard !line.isEmpty else { return }
        switch line.advance(automatic: automatic, repeatMode: repeatMode) {
        case .play, .replay:
            load(autoplay: true)
        case .finished:
            // Al terminar la última pista, conserva la selección y se detiene.
            audio.stopDecks()
            audio.pause()
            isPlaying = false
            clock.time = duration
            updateNowPlaying()
            saveSession()
        }
    }

    func previous() {
        if line.stepBack(elapsed: clock.time) {
            load(autoplay: true)
        } else {
            seek(0)
        }
    }

    func toggleShuffle() {
        line.setShuffled(!line.shuffled)
        UserDefaults.standard.set(line.shuffled, forKey: "shuffle")
    }

    func cycleRepeat() {
        repeatMode = RepeatMode(rawValue: (repeatMode.rawValue + 1) % 3) ?? .off
        UserDefaults.standard.set(repeatMode.rawValue, forKey: "repeat")
    }

    // MARK: Sesión

    private func saveSession() {
        let defaults = UserDefaults.standard
        defaults.set(line.items, forKey: "queue")
        defaults.set(line.originalItems, forKey: "originalQueue")
        defaults.set(line.index, forKey: "index")
        defaults.set(clock.time, forKey: "time")
        lastSessionSave = Date()
    }

    func restoreSession() {
        guard current == nil else { return }
        let defaults = UserDefaults.standard
        guard line.restore(items: defaults.stringArray(forKey: "queue") ?? [],
                           index: defaults.integer(forKey: "index"),
                           original: defaults.stringArray(forKey: "originalQueue"),
                           exists: { library.track($0) != nil }) else { return }
        load(autoplay: false, startAt: defaults.double(forKey: "time"))
    }

    // MARK: Reproducción

    private func load(autoplay: Bool, startAt: Double = 0) {
        audio.stopDecks()
        isPlaying = false
        var attempts = line.items.count
        var found: (Track, AVAudioFile)? = nil
        while attempts > 0, let id = line.current {
            if let opened = openFile(id) {
                found = opened
                break
            }
            line.skipBroken()     // salta archivos dañados o borrados
            attempts -= 1
        }
        guard let opened = found else {
            clear()
            return
        }
        let track = opened.0
        let file = opened.1
        audio.load(file)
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
        system.clear()
    }

    private func show(_ track: Track, file: AVAudioFile) {
        current = track
        duration = file.seconds
        counted = false
    }

    private func songFinished() {
        guard isPlaying, audio.isRunning else { return }
        if sleepAtTrackEnd {
            sleepAtTrackEnd = false
            line.jump(to: line.index + 1)
            load(autoplay: false)
            return
        }
        next(automatic: true)
    }

    func toggle() { isPlaying ? pause() : resume() }

    func resume() {
        guard audio.hasFile else { return }
        do {
            try system.activate()
            try audio.start()
        } catch {
            isPlaying = false
            return
        }
        if clock.time >= duration - 0.05 { clock.time = 0 }
        guard audio.play(from: clock.time) else { return }
        isPlaying = true
        updateNowPlaying()
    }

    func pause() {
        guard isPlaying else { return }
        updateTime()
        audio.finishFade()
        audio.cancel()
        audio.pause()
        isPlaying = false
        updateNowPlaying()
        saveSession()
    }

    func seek(_ target: Double) {
        audio.finishFade()
        let wasPlaying = isPlaying
        audio.cancel()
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
            audio.stopDecks()
            audio.stop()
            isPlaying = false
            line.clear()
            clear()
        } else {
            audio.finishFade()
            line.remove(ids)
        }
        library.delete(list)
        saveSession()
    }

    private func updateTime() {
        guard isPlaying, let position = audio.position else { return }
        clock.time = min(position, duration)
    }

    private func tick() {
        if let end = sleepUntil, Date() >= end {
            sleepUntil = nil
            pause()
        }
        guard isPlaying, audio.isRunning else { return }
        updateTime()
        if !counted, clock.time >= min(20, duration * 0.5), let id = current?.id {
            counted = true
            library.registerPlay(id)
            saveSession()
        }
        // Guarda la posición periódicamente para reducir la pérdida si iOS cierra la app.
        if Date().timeIntervalSince(lastSessionSave) >= 5 { saveSession() }
        if audio.isFading { audio.stepFade() } else { startFadeIfNeeded() }
    }

    private func startFadeIfNeeded() {
        let remaining = duration - clock.time
        guard !sleepAtTrackEnd,
              Crossfade.shouldStart(crossfade: crossfade, duration: duration, time: clock.time),
              let nextIndex = line.followingIndex(repeatMode: repeatMode),
              let opened = openFile(queue[nextIndex]) else { return }
        let track = opened.0
        let file = opened.1
        // Evita iniciar un fundido que no pueda completarse antes de acabar la pista entrante.
        guard file.seconds > crossfade,
              audio.crossfade(to: file, length: remaining / max(rate, 0.5)) else { return }
        line.jump(to: nextIndex)
        show(track, file: file)
        clock.time = 0
        updateNowPlaying()
    }

    // MARK: Audio Lab

    func setGain(_ value: Float, band: Int) {
        settings.setGain(value, band: band, saving: .standard)
        audio.apply(settings)
    }

    func setEqualizer(_ values: [Float]) {
        settings.setEqualizer(values, saving: .standard)
        audio.apply(settings)
    }

    func setRate(_ value: Double) {
        settings.setRate(value, saving: .standard)
        audio.apply(settings)
        updateNowPlaying()
    }

    func setPitch(_ value: Double) {
        settings.setPitch(value, saving: .standard)
        audio.apply(settings)
    }

    func setBass(_ value: Double) {
        settings.setBass(value, saving: .standard)
        audio.apply(settings)
    }

    func setSpace(_ value: Double) {
        settings.setSpace(value, saving: .standard)
        audio.apply(settings)
    }

    func setCrossfade(_ value: Double) {
        settings.setCrossfade(value, saving: .standard)
    }

    func setSleepTimer(minutes: Int) {
        sleepAtTrackEnd = false
        sleepUntil = minutes > 0 ? Date().addingTimeInterval(Double(minutes) * 60) : nil
    }

    func sleepAfterTrack() {
        sleepUntil = nil
        sleepAtTrackEnd = true
        audio.finishFade()
    }

    // MARK: Sistema

    private func handle(_ event: SystemEvent) {
        switch event {
        case .play: resume()
        case .pause: pause()
        case .toggle: toggle()
        case .next: next()
        case .previous: previous()
        case .seek(let target): seek(target)
        case .interruptionBegan:
            if interruption.began(wasPlaying: isPlaying) { pause() }
        case .interruptionEnded(let shouldResume):
            if interruption.ended(shouldResume: shouldResume) { resume() }
        case .routeChanged(let lostDevice):
            refreshOutput()
            if lostDevice { pause() }     // se desconectaron los audífonos
        }
    }

    // iOS rebuilt the audio setup while a song was playing.
    private func recover() {
        guard isPlaying, !audio.isRunning else { return }
        audio.finishFade()
        isPlaying = false
        resume()
    }

    private func refreshOutput() {
        outputName = system.outputName ?? tr("Altavoz")
    }

    private func updateNowPlaying() {
        guard let current else { return }
        system.show(NowPlayingItem(title: current.title, artist: current.artist, album: current.album,
                                   duration: duration, elapsed: clock.time, rate: isPlaying ? rate : 0.0,
                                   artwork: library.artwork(for: current.id)))
    }
}
