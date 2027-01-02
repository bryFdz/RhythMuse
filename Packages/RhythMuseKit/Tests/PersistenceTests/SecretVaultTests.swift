import Testing
@testable import RhythMusePersistence

private final class MemorySecure: SecretStore, @unchecked Sendable {
    var values: [String: String] = [:]
    var fails = false
    func read(_ name: String) -> String? { values[name] }
    func write(_ value: String, for name: String) -> Bool {
        if fails { return false }
        values[name] = value
        return true
    }
    func delete(_ name: String) { values[name] = nil }
}

private final class MemoryPlain: PlainStore {
    var values: [String: String] = [:]
    func plainString(_ name: String) -> String? { values[name] }
    func setPlain(_ value: String?, for name: String) { values[name] = value }
}

private func vault(_ secure: MemorySecure, _ plain: MemoryPlain, build: String = "15") -> SecretVault {
    SecretVault(secure: secure, plain: plain, build: build)
}

@Test func thePlainCopyStaysUntilALaterBuildReadsTheKey() {
    let secure = MemorySecure(), plain = MemoryPlain()
    plain.values = ["youtubeKey": " abc ", "lang": "es"]
    #expect(vault(secure, plain).migrate(["youtubeKey", "telegramApiHash"]).isEmpty)
    #expect(secure.values == ["youtubeKey": "abc"])
    #expect(plain.values["youtubeKey"] == "abc")
    vault(secure, plain).migrate(["youtubeKey"])                     // same build again
    #expect(plain.values["youtubeKey"] == "abc")
    vault(secure, plain, build: "16").migrate(["youtubeKey"])
    #expect(plain.values["youtubeKey"] == nil)
    #expect(plain.values["lang"] == "es")
    #expect(vault(secure, plain, build: "16").value("youtubeKey") == "abc")
}

@Test func aKeychainLostInAnUpdateIsFilledAgain() {
    let secure = MemorySecure(), plain = MemoryPlain()
    plain.values = ["youtubeKey": "abc"]
    vault(secure, plain).migrate(["youtubeKey"])
    secure.values = [:]                                              // lost when signing again
    let later = vault(secure, plain, build: "16")
    later.migrate(["youtubeKey"])
    #expect(later.value("youtubeKey") == "abc")
    #expect(plain.values["youtubeKey"] == "abc")
}

@Test func aFailingKeychainNeverLosesAKey() {
    let secure = MemorySecure(), plain = MemoryPlain()
    secure.fails = true
    plain.values = ["youtubeKey": "abc"]
    let keys = vault(secure, plain)
    #expect(keys.migrate(["youtubeKey"]) == ["youtubeKey"])
    #expect(keys.value("youtubeKey") == "abc")
}

@Test func aNewKeyIsNotHiddenByAnOldSecureOne() {
    let secure = MemorySecure(), plain = MemoryPlain()
    let keys = vault(secure, plain)
    #expect(keys.set("old", for: "k"))
    secure.fails = true
    #expect(keys.set("new", for: "k") == false)
    #expect(keys.value("k") == "new")
}

@Test func clearingAKeyRemovesBothCopies() {
    let secure = MemorySecure(), plain = MemoryPlain()
    let keys = vault(secure, plain)
    keys.set("x", for: "k")
    keys.set("", for: "k")
    #expect(keys.value("k") == "")
    #expect(plain.values["k"] == nil)
    #expect(secure.values["k"] == nil)
}
