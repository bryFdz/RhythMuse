import Foundation
import RhythMuseCore
@testable import RhythMuseModules

final class Calls: @unchecked Sendable {
    private let lock = NSLock()
    private var list: [String] = []
    func add(_ id: String) { lock.lock(); list.append(id); lock.unlock() }
    var ids: [String] { lock.lock(); defer { lock.unlock() }; return list }
}

struct FakeLyrics: LyricsModule {
    enum Behaviour: Sendable {
        case answer(LyricsAnswer?)
        case fail
        case hang
    }
    let id: String
    var behaviour: Behaviour = .answer(nil)
    var calls = Calls()
    var minimumAPI = 1

    var descriptor: ModuleDescriptor {
        ModuleDescriptor(id: id, name: id, summary: "", version: "1", minimumAPI: minimumAPI, capabilities: [.lyrics],
                         settings: [SettingField(key: "lang", label: "Language", kind: .text, defaultValue: "es"),
                                    SettingField(key: "token", label: "Token", kind: .secret)])
    }

    func lyrics(for query: TrackQuery) async throws -> LyricsAnswer? {
        calls.add(id)
        switch behaviour {
        case .answer(let answer): return answer
        case .fail: throw SourceError(text: "down")
        case .hang:
            // Ignores cancellation on purpose.
            await withCheckedContinuation { (done: CheckedContinuation<Void, Never>) in
                DispatchQueue.global().asyncAfter(deadline: .now() + 3) { done.resume() }
            }
            return nil
        }
    }
}

final class MemoryStore: RegistryStore, @unchecked Sendable {
    var saved: RegistrySnapshot?
    var unreadable = false
    var saves = 0
    func load() throws -> RegistrySnapshot? {
        if unreadable { throw SourceError(text: "damaged") }
        return saved
    }
    func save(_ snapshot: RegistrySnapshot) throws {
        saved = snapshot
        saves += 1
    }
}

final class MemorySecrets: ModuleSecrets, @unchecked Sendable {
    var values: [String: String] = [:]
    func value(_ name: String) -> String { values[name] ?? "" }
    func setSecret(_ value: String, for name: String) { values[name] = value }
}
