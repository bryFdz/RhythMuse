import Foundation
import RhythMuseCore

// What is saved. Ids of modules this version does not know are kept, not dropped.
public struct RegistrySnapshot: Codable, Equatable, Sendable {
    public var formatVersion = 1
    public var enabled: [String: Bool] = [:]
    public var order: [String] = []
    public var settings: [String: [String: String]] = [:]
    public var seeded = false

    public init() {}
}

public protocol RegistryStore: Sendable {
    func load() throws -> RegistrySnapshot?
    func save(_ snapshot: RegistrySnapshot) throws
}

public protocol ModuleSecrets: Sendable {
    func value(_ name: String) -> String
    func setSecret(_ value: String, for name: String)
}

public enum RegistryError: Error, Equatable {
    case duplicate(String)
    case incompatible(String, needs: Int, has: Int)
    case unknownModule(String)
    case unknownSetting(String)
    case storeUnreadable        // saved choices exist but cannot be read: change nothing
}

public actor ModuleRegistry {
    private let store: any RegistryStore
    private let secrets: any ModuleSecrets
    private let apiVersion: Int
    private var snapshot = RegistrySnapshot()
    private var readable = true
    private var modules: [String: any RhythMuseModule] = [:]
    private var registration: [String] = []

    public init(store: any RegistryStore, secrets: any ModuleSecrets, apiVersion: Int = ModuleAPI.current) {
        self.store = store
        self.secrets = secrets
        self.apiVersion = apiVersion
        do {
            if let saved = try store.load() { snapshot = saved }
        } catch {
            readable = false
        }
    }

    public var isStoreReadable: Bool { readable }

    public func register(_ module: any RhythMuseModule) throws {
        let info = module.descriptor
        guard modules[info.id] == nil else { throw RegistryError.duplicate(info.id) }
        guard info.minimumAPI <= apiVersion else {
            throw RegistryError.incompatible(info.id, needs: info.minimumAPI, has: apiVersion)
        }
        modules[info.id] = module
        registration.append(info.id)
    }

    // Registered modules in the user's order; new ones go last, as registered.
    public func descriptors() -> [ModuleDescriptor] {
        orderedIDs().compactMap { modules[$0]?.descriptor }
    }

    // Optional modules start off.
    public func isEnabled(_ id: String) -> Bool {
        snapshot.enabled[id] ?? false
    }

    public func setEnabled(_ id: String, _ on: Bool) throws {
        guard modules[id] != nil else { throw RegistryError.unknownModule(id) }
        try change { $0.enabled[id] = on }
    }

    // Puts these ids first, in this order; the rest keep their places behind them.
    public func setOrder(_ ids: [String]) throws {
        var seen = Set<String>()
        let first = ids.filter { seen.insert($0).inserted }
        let rest = fullOrder().filter { !seen.contains($0) }
        try change { $0.order = first + rest }
    }

    // Once, on the first run with modules: someone upgrading keeps what they already used.
    public func seed(enabling used: Set<String>) throws {
        guard !snapshot.seeded else { return }
        try change { next in
            for id in used where next.enabled[id] == nil { next.enabled[id] = true }
            next.seeded = true
        }
    }

    public func enabledModules<M>(_ type: M.Type = M.self, for capability: Capability) -> [(id: String, module: M)] {
        orderedIDs().compactMap { id -> (id: String, module: M)? in
            guard isEnabled(id), let module = modules[id], module.descriptor.capabilities.contains(capability),
                  let typed = module as? M else { return nil }
            return (id, typed)
        }
    }

    public func setting(_ key: String, of id: String) -> String {
        guard let field = field(key, of: id) else { return "" }
        if field.kind == .secret { return secrets.value("\(id).\(key)") }
        return snapshot.settings[id]?[key] ?? field.defaultValue
    }

    public func set(_ value: String, for key: String, of id: String) throws {
        guard modules[id] != nil else { throw RegistryError.unknownModule(id) }
        guard let field = field(key, of: id) else { throw RegistryError.unknownSetting(key) }
        if field.kind == .secret {
            secrets.setSecret(value, for: "\(id).\(key)")      // never in the saved snapshot
        } else {
            try change { $0.settings[id, default: [:]][key] = value }
        }
    }

    private func field(_ key: String, of id: String) -> SettingField? {
        modules[id]?.descriptor.settings.first { $0.key == key }
    }

    private func fullOrder() -> [String] {
        let known = Set(snapshot.order)
        return snapshot.order + registration.filter { !known.contains($0) }
    }

    private func orderedIDs() -> [String] {
        fullOrder().filter { modules[$0] != nil }
    }

    private func change(_ edit: (inout RegistrySnapshot) -> Void) throws {
        guard readable else { throw RegistryError.storeUnreadable }
        var next = snapshot
        edit(&next)
        try store.save(next)
        snapshot = next
    }
}
