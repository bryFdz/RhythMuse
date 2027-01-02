import Foundation
import Testing
import RhythMuseCore
@testable import RhythMuseModules

private func registry(_ store: MemoryStore = MemoryStore(), _ secrets: MemorySecrets = MemorySecrets(),
                      _ ids: [String] = ["one", "two"]) async throws -> ModuleRegistry {
    let registry = ModuleRegistry(store: store, secrets: secrets)
    for id in ids { try await registry.register(FakeLyrics(id: id)) }
    return registry
}

private func active(_ registry: ModuleRegistry) async -> [String] {
    await registry.enabledModules((any LyricsModule).self, for: .lyrics).map(\.id)
}

@Test func modulesStartOff() async throws {
    let r = try await registry()
    #expect(await active(r).isEmpty)
    try await r.setEnabled("two", true)
    #expect(await active(r) == ["two"])
    try await r.setEnabled("two", false)
    #expect(await active(r).isEmpty)
}

@Test func duplicatesAndNewerModulesAreRefused() async throws {
    let r = try await registry()
    await #expect(throws: RegistryError.duplicate("one")) { try await r.register(FakeLyrics(id: "one")) }
    await #expect(throws: RegistryError.incompatible("new", needs: 2, has: 1)) {
        try await r.register(FakeLyrics(id: "new", minimumAPI: 2))
    }
}

@Test func theUsersOrderIsKeptAcrossLaunches() async throws {
    let store = MemoryStore()
    let first = try await registry(store)
    try await first.setEnabled("one", true)
    try await first.setEnabled("two", true)
    try await first.setOrder(["two"])
    let second = try await registry(store, MemorySecrets(), ["one", "two", "three"])
    #expect(await active(second) == ["two", "one"])
    #expect(await second.descriptors().map(\.id) == ["two", "one", "three"])
}

@Test func modulesOfAnotherVersionAreNotForgotten() async throws {
    let store = MemoryStore()
    var saved = RegistrySnapshot()
    saved.order = ["future", "one"]
    saved.enabled = ["future": true]
    store.saved = saved
    let r = try await registry(store)
    try await r.setOrder(["two"])
    #expect(store.saved?.order.contains("future") == true)
    #expect(store.saved?.enabled["future"] == true)
}

@Test func upgradingEnablesWhatWasUsedOnlyOnce() async throws {
    let r = try await registry()
    try await r.seed(enabling: ["two"])
    #expect(await active(r) == ["two"])
    try await r.setEnabled("two", false)
    try await r.seed(enabling: ["two"])
    #expect(await active(r).isEmpty)
}

@Test func secretsNeverReachTheSavedFile() async throws {
    let store = MemoryStore(), secrets = MemorySecrets()
    let r = try await registry(store, secrets)
    #expect(await r.setting("lang", of: "one") == "es")
    try await r.set("fr", for: "lang", of: "one")
    try await r.set("s3cret", for: "token", of: "one")
    #expect(await r.setting("token", of: "one") == "s3cret")
    let written = try JSONEncoder().encode(store.saved)
    #expect(!String(decoding: written, as: UTF8.self).contains("s3cret"))
}

@Test func unreadableChoicesAreNotReplaced() async throws {
    let store = MemoryStore()
    store.unreadable = true
    let r = try await registry(store)
    await #expect(throws: RegistryError.storeUnreadable) { try await r.setEnabled("one", true) }
    #expect(store.saves == 0)
}
