import Testing
import RhythMuseCore
@testable import RhythMuseModules

private let query = TrackQuery(title: "Song")
private let plain = LyricsAnswer(text: "plain", synced: false)
private let synced = LyricsAnswer(text: "[00:01.00]synced", synced: true)

private func list(_ modules: [FakeLyrics]) -> [(id: String, module: FakeLyrics)] {
    modules.map { ($0.id, $0) }
}

private func lyrics(_ resolver: ProviderResolver, _ modules: [FakeLyrics]) async throws -> Resolution<LyricsAnswer> {
    try await resolver.best(list(modules), ideal: 2, rank: { $0.synced ? 2 : 1 },
                            ask: { try await $0.lyrics(for: query) })
}

@Test func stopsAtTheFirstGoodAnswer() async throws {
    let calls = Calls()
    let found = try await lyrics(ProviderResolver(), [
        FakeLyrics(id: "a", behaviour: .answer(synced), calls: calls),
        FakeLyrics(id: "b", behaviour: .answer(synced), calls: calls)
    ])
    #expect(found.provider == "a")
    #expect(calls.ids == ["a"])
}

@Test func movesOnAfterAFailureOrNoAnswer() async throws {
    let calls = Calls()
    let found = try await lyrics(ProviderResolver(), [
        FakeLyrics(id: "a", behaviour: .fail, calls: calls),
        FakeLyrics(id: "b", calls: calls),
        FakeLyrics(id: "c", behaviour: .answer(synced), calls: calls)
    ])
    #expect(found.provider == "c")
    #expect(found.failures.map(\.id) == ["a"])
    #expect(calls.ids == ["a", "b", "c"])
}

@Test func keepsPlainLyricsInReserve() async throws {
    let better = try await lyrics(ProviderResolver(), [
        FakeLyrics(id: "a", behaviour: .answer(plain)), FakeLyrics(id: "b", behaviour: .answer(synced))
    ])
    #expect(better.provider == "b")
    let reserve = try await lyrics(ProviderResolver(), [
        FakeLyrics(id: "a", behaviour: .answer(plain)), FakeLyrics(id: "b", behaviour: .fail)
    ])
    #expect(reserve.provider == "a")
}

@Test func aProviderThatIgnoresCancellationDoesNotBlock() async throws {
    let start = ContinuousClock.now
    let found = try await lyrics(ProviderResolver(timeout: 0.1), [
        FakeLyrics(id: "slow", behaviour: .hang), FakeLyrics(id: "ok", behaviour: .answer(synced))
    ])
    #expect(found.provider == "ok")
    #expect(found.failures.first?.error is ProviderTimeout)
    #expect(ContinuousClock.now - start < .seconds(2))
}

@Test func aProviderThatKeepsFailingIsSkipped() async throws {
    let calls = Calls()
    let resolver = ProviderResolver(failureLimit: 2)
    for _ in 0..<4 { _ = try await lyrics(resolver, [FakeLyrics(id: "a", behaviour: .fail, calls: calls)]) }
    #expect(calls.ids.count == 2)
    #expect(await resolver.isSkipped("a"))
}

@Test func cancellingStopsTheChain() async throws {
    let calls = Calls()
    let task = Task {
        try await lyrics(ProviderResolver(), [
            FakeLyrics(id: "slow", behaviour: .hang, calls: calls), FakeLyrics(id: "next", calls: calls)
        ])
    }
    try await Task.sleep(nanoseconds: 100_000_000)
    task.cancel()
    await #expect(throws: CancellationError.self) { try await task.value }
    #expect(calls.ids == ["slow"])
}

@Test func collectsUntilThereAreEnoughWithoutRepeats() async throws {
    let calls = Calls()
    let sources: [(id: String, module: [String])] = [("a", ["1", "2"]), ("b", ["2", "3"]), ("c", ["4"])]
    let found = try await ProviderResolver().collect(sources, enough: 3) { (items: [String]) -> [String] in
        calls.add(items.joined())
        return items
    }
    #expect(found.items == ["1", "2", "3"])
    #expect(calls.ids == ["12", "23"])
}
