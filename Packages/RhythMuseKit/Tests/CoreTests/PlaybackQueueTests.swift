import Testing
@testable import RhythMuseCore

private struct Seeded: RandomNumberGenerator {
    var state: UInt64
    mutating func next() -> UInt64 {
        state &+= 0x9E3779B97F4A7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58476D1CE4E5B9
        z = (z ^ (z >> 27)) &* 0x94D049BB133111EB
        return z ^ (z >> 31)
    }
}

private func queue(_ ids: [String], at start: Int = 0) -> PlaybackQueue {
    var q = PlaybackQueue()
    q.start(ids, at: start)
    return q
}

@Test func startsAtTheChosenSong() {
    let q = queue(["a", "b", "c"], at: 1)
    #expect(q.current == "b")
    #expect(q.upcoming == ["c"])
}

@Test func ignoresAStartOutsideTheList() {
    #expect(queue(["a"], at: 5).isEmpty)
}

@Test func shuffleKeepsTheChosenSongFirstAndLosesNothing() {
    var q = PlaybackQueue()
    var random = Seeded(state: 1)
    q.start(["a", "b", "c", "d"], at: 2, shuffle: true, using: &random)
    #expect(q.current == "c")
    #expect(q.items.sorted() == ["a", "b", "c", "d"])
    q.setShuffled(false)
    #expect(q.items == ["a", "b", "c", "d"])
    #expect(q.current == "c")
}

@Test func playNextStaysNextAfterUnshuffling() {
    var q = PlaybackQueue()
    var random = Seeded(state: 7)
    q.start(["a", "b", "c", "d"], at: 1, shuffle: true, using: &random)
    q.insert(["x", "y"], next: true)
    #expect(q.upcoming.prefix(2) == ["x", "y"])
    q.setShuffled(false)
    #expect(q.items == ["a", "b", "x", "y", "c", "d"])
}

@Test func addToQueueGoesLastInBothOrders() {
    var q = queue(["a", "b", "c"])
    q.insert(["x"], next: false)
    #expect(q.items == ["a", "b", "c", "x"])
    #expect(q.originalItems == ["a", "b", "c", "x"])
}

@Test func endOfQueueDependsOnRepeatAndOnWhoAsked() {
    var stop = queue(["a", "b"], at: 1)
    #expect(stop.advance(automatic: true, repeatMode: .off) == .finished)
    #expect(stop.current == "b")

    var again = queue(["a", "b"], at: 1)
    #expect(again.advance(automatic: true, repeatMode: .all) == .play)
    #expect(again.current == "a")

    var byHand = queue(["a", "b"], at: 1)
    #expect(byHand.advance(automatic: false, repeatMode: .off) == .play)
    #expect(byHand.current == "a")

    var one = queue(["a", "b"])
    #expect(one.advance(automatic: true, repeatMode: .one) == .replay)
    #expect(one.current == "a")
}

@Test func previousRestartsAfterThreeSeconds() {
    var q = queue(["a", "b"], at: 1)
    #expect(q.stepBack(elapsed: 10) == false)
    #expect(q.stepBack(elapsed: 1) == true)
    #expect(q.current == "a")
    #expect(q.stepBack(elapsed: 1) == false)
}

@Test func crossfadeHasNowhereToGoOnTheLastSongOrOnRepeatOne() {
    let last = queue(["a", "b"], at: 1)
    #expect(last.followingIndex(repeatMode: .off) == nil)
    #expect(last.followingIndex(repeatMode: .all) == 0)
    #expect(queue(["a", "b"]).followingIndex(repeatMode: .one) == nil)
}

@Test func removingSongsKeepsTheCurrentOne() {
    var q = queue(["a", "b", "c"], at: 2)
    q.remove(["a"])
    #expect(q.current == "c")
    #expect(q.items == ["b", "c"])
}

@Test func restoreSkipsMissingSongsAndKeepsTheSameRepeatedEntry() {
    var q = PlaybackQueue()
    let ok = q.restore(items: ["a", "gone", "b", "a"], index: 3, original: nil) { $0 != "gone" }
    #expect(ok)
    #expect(q.items == ["a", "b", "a"])
    #expect(q.index == 2)
}

@Test func restoreRefusesWhenTheCurrentSongIsGone() {
    var q = PlaybackQueue()
    #expect(q.restore(items: ["a", "gone"], index: 1, original: nil) { $0 != "gone" } == false)
    #expect(q.isEmpty)
}
