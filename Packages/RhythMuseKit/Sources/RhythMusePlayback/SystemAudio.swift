#if os(iOS)
import AVFoundation
import MediaPlayer
import UIKit

public struct NowPlayingItem {
    public var title: String
    public var artist: String
    public var album: String
    public var duration: Double
    public var elapsed: Double
    public var rate: Double
    public var artwork: UIImage?

    public init(title: String, artist: String, album: String, duration: Double,
                elapsed: Double, rate: Double, artwork: UIImage?) {
        self.title = title
        self.artist = artist
        self.album = album
        self.duration = duration
        self.elapsed = elapsed
        self.rate = rate
        self.artwork = artwork
    }
}

// What iOS asks of the player: lock screen buttons, calls and headphones.
public enum SystemEvent {
    case play, pause, toggle, next, previous
    case seek(Double)
    case interruptionBegan
    case interruptionEnded(shouldResume: Bool)
    case routeChanged(lostDevice: Bool)
}

// The audio session, the lock screen and the notifications that go with them.
@MainActor
public final class SystemAudio {
    private var handler: ((SystemEvent) -> Void)?

    public init() {}

    public func start(_ handler: @escaping (SystemEvent) -> Void) {
        self.handler = handler
        try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .default)
        setupRemoteCommands()
        setupNotifications()
    }

    public func activate() throws {
        try AVAudioSession.sharedInstance().setActive(true)
    }

    // Nil when the sound comes out of the phone itself.
    public var outputName: String? {
        let port = AVAudioSession.sharedInstance().currentRoute.outputs.first
        if port == nil || port?.portType == .builtInSpeaker || port?.portType == .builtInReceiver { return nil }
        return port?.portName
    }

    public func show(_ item: NowPlayingItem) {
        var info: [String: Any] = [
            MPMediaItemPropertyTitle: item.title,
            MPMediaItemPropertyArtist: item.artist,
            MPMediaItemPropertyAlbumTitle: item.album,
            MPMediaItemPropertyPlaybackDuration: item.duration,
            MPNowPlayingInfoPropertyElapsedPlaybackTime: item.elapsed,
            MPNowPlayingInfoPropertyPlaybackRate: item.rate
        ]
        if let image = item.artwork { info[MPMediaItemPropertyArtwork] = makeArtwork(image) }
        MPNowPlayingInfoCenter.default().nowPlayingInfo = info
    }

    public func clear() {
        MPNowPlayingInfoCenter.default().nowPlayingInfo = nil
    }

    private func send(_ event: SystemEvent) { handler?(event) }

    private func setupNotifications() {
        let center = NotificationCenter.default
        center.addObserver(forName: AVAudioSession.interruptionNotification, object: nil, queue: .main) { [weak self] note in
            let type = (note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt)
                .flatMap { AVAudioSession.InterruptionType(rawValue: $0) }
            let options = AVAudioSession.InterruptionOptions(
                rawValue: note.userInfo?[AVAudioSessionInterruptionOptionKey] as? UInt ?? 0)
            Task { @MainActor in
                if type == .began {
                    self?.send(.interruptionBegan)
                } else if type == .ended {
                    self?.send(.interruptionEnded(shouldResume: options.contains(.shouldResume)))
                }
            }
        }
        center.addObserver(forName: AVAudioSession.routeChangeNotification, object: nil, queue: .main) { [weak self] note in
            let raw = note.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt ?? 0
            let lost = AVAudioSession.RouteChangeReason(rawValue: raw) == .oldDeviceUnavailable
            Task { @MainActor in self?.send(.routeChanged(lostDevice: lost)) }
        }
    }

    private func setupRemoteCommands() {
        let c = MPRemoteCommandCenter.shared()
        func on(_ command: MPRemoteCommand, _ event: SystemEvent) {
            command.addTarget { [weak self] _ in
                Task { @MainActor in self?.send(event) }
                return .success
            }
        }
        on(c.playCommand, .play)
        on(c.pauseCommand, .pause)
        on(c.togglePlayPauseCommand, .toggle)
        on(c.nextTrackCommand, .next)
        on(c.previousTrackCommand, .previous)
        c.changePlaybackPositionCommand.addTarget { [weak self] event in
            guard let event = event as? MPChangePlaybackPositionCommandEvent else { return .commandFailed }
            let target = event.positionTime
            Task { @MainActor in self?.send(.seek(target)) }
            return .success
        }
    }
}

// Fuera del actor principal: el sistema llama a este bloque desde otro hilo.
private func makeArtwork(_ image: UIImage) -> MPMediaItemArtwork {
    MPMediaItemArtwork(boundsSize: image.size) { _ in image }
}
#endif
