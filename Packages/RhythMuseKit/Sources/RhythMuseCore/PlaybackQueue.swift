import Foundation

public enum RepeatMode: Int, Sendable {
    case off, all, one
}

// The order songs play in, with no audio in it, so every rule can be tested.
public struct PlaybackQueue: Equatable, Sendable {
    public private(set) var items: [String] = []
    public private(set) var index = 0
    public private(set) var shuffled: Bool
    private var original: [String] = []      // the order to return to when shuffle is turned off

    public enum Advance: Equatable, Sendable {
        case play        // load the song at `index` and play it
        case replay      // same song again
        case finished    // nothing left: stay on the last song, stopped
    }

    public init(shuffled: Bool = false) {
        self.shuffled = shuffled
    }

    public var originalItems: [String] { original }
    public var isEmpty: Bool { items.isEmpty }
    public var current: String? { items.indices.contains(index) ? items[index] : nil }
    public var upcoming: [String] {
        index + 1 < items.count ? Array(items[(index + 1)...]) : []
    }

    public mutating func start(_ ids: [String], at start: Int = 0, shuffle: Bool? = nil) {
        var generator = SystemRandomNumberGenerator()
        self.start(ids, at: start, shuffle: shuffle, using: &generator)
    }

    public mutating func start<G: RandomNumberGenerator>(_ ids: [String], at start: Int, shuffle: Bool?,
                                                         using generator: inout G) {
        guard ids.indices.contains(start) else { return }
        if let shuffle { shuffled = shuffle }
        original = ids
        if shuffled {
            var rest = ids
            let first = rest.remove(at: start)
            items = [first] + rest.shuffled(using: &generator)
            index = 0
        } else {
            items = ids
            index = start
        }
    }

    // "Next" goes right after the current song in both orders; "add to queue" goes last.
    public mutating func insert(_ ids: [String], next: Bool) {
        guard !items.isEmpty else {
            start(ids)
            return
        }
        let playing = current
        items.insert(contentsOf: ids, at: next ? min(index + 1, items.count) : items.count)
        if next, let playing, let spot = original.firstIndex(of: playing) {
            original.insert(contentsOf: ids, at: spot + 1)
        } else {
            original.append(contentsOf: ids)
        }
    }

    public mutating func setUpcoming(_ ids: [String]) {
        guard items.indices.contains(index) else { return }
        items = Array(items[0...index]) + ids
        original = items
    }

    @discardableResult
    public mutating func jump(to position: Int) -> Bool {
        guard items.indices.contains(position) else { return false }
        index = position
        return true
    }

    public mutating func advance(automatic: Bool, repeatMode: RepeatMode) -> Advance {
        guard !items.isEmpty else { return .finished }
        if automatic && repeatMode == .one { return .replay }
        if index + 1 < items.count {
            index += 1
            return .play
        }
        if automatic && repeatMode == .off { return .finished }
        index = 0
        return .play
    }

    // True when it moved back; false when the current song should start over.
    public mutating func stepBack(elapsed: Double) -> Bool {
        guard elapsed <= 3, index > 0 else { return false }
        index -= 1
        return true
    }

    // The song a crossfade would lead into, if any.
    public func followingIndex(repeatMode: RepeatMode) -> Int? {
        guard items.count > 1, repeatMode != .one else { return nil }
        if index + 1 < items.count { return index + 1 }
        return repeatMode == .all ? 0 : nil
    }

    // Moves past a file that cannot be opened.
    public mutating func skipBroken() {
        guard !items.isEmpty else { return }
        index = (index + 1) % items.count
    }

    public mutating func setShuffled(_ value: Bool) {
        var generator = SystemRandomNumberGenerator()
        setShuffled(value, using: &generator)
    }

    public mutating func setShuffled<G: RandomNumberGenerator>(_ value: Bool, using generator: inout G) {
        shuffled = value
        guard let playing = current else { return }
        if value {
            var rest = items
            rest.remove(at: index)
            items = [playing] + rest.shuffled(using: &generator)
            index = 0
        } else {
            items = original
            index = items.firstIndex(of: playing) ?? 0
        }
    }

    public mutating func remove(_ ids: Set<String>) {
        let playing = current
        items.removeAll { ids.contains($0) }
        original.removeAll { ids.contains($0) }
        index = items.firstIndex { $0 == playing } ?? 0
    }

    public mutating func clear() {
        items = []
        original = []
        index = 0
    }

    // Rebuilds the saved queue without songs that no longer exist. Refuses if the saved
    // current song is gone.
    @discardableResult
    public mutating func restore(items saved: [String], index savedIndex: Int, original savedOriginal: [String]?,
                                 exists: (String) -> Bool) -> Bool {
        guard saved.indices.contains(savedIndex), exists(saved[savedIndex]) else { return false }
        let existing = saved.filter(exists)
        index = saved[..<savedIndex].filter(exists).count
        items = existing
        original = (savedOriginal ?? existing).filter(exists)
        return true
    }
}
