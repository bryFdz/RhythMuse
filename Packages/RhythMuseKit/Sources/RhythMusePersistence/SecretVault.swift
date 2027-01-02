import Foundation
#if canImport(Security)
import Security
#endif

public protocol SecretStore: Sendable {
    func read(_ name: String) -> String?
    func write(_ value: String, for name: String) -> Bool
    func delete(_ name: String)
}

// Plain storage used before, and the fallback when the keychain is not available.
public protocol PlainStore: AnyObject {
    func plainString(_ name: String) -> String?
    func setPlain(_ value: String?, for name: String)
}

extension UserDefaults: PlainStore {
    public func plainString(_ name: String) -> String? { string(forKey: name) }
    public func setPlain(_ value: String?, for name: String) {
        if let value { set(value, forKey: name) } else { removeObject(forKey: name) }
    }
}

#if canImport(Security)
public struct KeychainStore: SecretStore {
    private let service: String

    public init(service: String) {
        self.service = service
    }

    private func query(_ name: String) -> [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: service,
         kSecAttrAccount as String: name]
    }

    public func read(_ name: String) -> String? {
        var request = query(name)
        request[kSecReturnData as String] = true
        request[kSecMatchLimit as String] = kSecMatchLimitOne
        var found: CFTypeRef?
        guard SecItemCopyMatching(request as CFDictionary, &found) == errSecSuccess,
              let bytes = found as? Data else { return nil }
        return String(data: bytes, encoding: .utf8)
    }

    public func write(_ value: String, for name: String) -> Bool {
        let attributes: [String: Any] = [
            kSecValueData as String: Data(value.utf8),
            kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        ]
        var status = SecItemUpdate(query(name) as CFDictionary, attributes as CFDictionary)
        if status == errSecItemNotFound {
            status = SecItemAdd(query(name).merging(attributes) { a, _ in a } as CFDictionary, nil)
        }
        return status == errSecSuccess
    }

    public func delete(_ name: String) {
        SecItemDelete(query(name) as CFDictionary)
    }
}
#endif

// Keys typed by the user. They go to the secure store, but the plain copy stays until a later build
// of the app has read them back: only then is it known that the keychain survives an update
// (an unsigned app that is signed again on the phone may lose it).
public final class SecretVault: @unchecked Sendable {
    private static let provenFlag = "keychain.proven"
    private static let writtenBy = "keychain.writtenBy"

    private let secure: any SecretStore
    private let plain: PlainStore
    private let build: String
    private let lock = NSLock()
    private var cache: [String: String] = [:]    // the node canvas asks on every frame

    public init(secure: any SecretStore, plain: PlainStore, build: String) {
        self.secure = secure
        self.plain = plain
        self.build = build
    }

    private var proven: Bool { plain.plainString(Self.provenFlag) != nil }

    public func value(_ name: String) -> String {
        lock.lock()
        defer { lock.unlock() }
        if let found = cache[name] { return found }
        let found = clean(secure.read(name) ?? plain.plainString(name) ?? "")
        cache[name] = found
        return found
    }

    // Forgets what was read, for a keychain that was not available a moment ago.
    public func refresh() {
        lock.lock()
        defer { lock.unlock() }
        cache = [:]
    }

    // True when the value is held securely (or was cleared).
    @discardableResult
    public func set(_ value: String, for name: String) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        let value = clean(value)
        cache[name] = value
        if value.isEmpty {
            secure.delete(name)
            plain.setPlain(nil, for: name)
            return true
        }
        if secure.write(value, for: name), secure.read(name) == value {
            if proven {
                plain.setPlain(nil, for: name)
            } else {
                plain.setPlain(value, for: name)
                plain.setPlain(build, for: Self.writtenBy)
            }
            return true
        }
        secure.delete(name)          // an older secure value must not hide the new one
        plain.setPlain(value, for: name)
        return false
    }

    // Moves keys saved by earlier versions. Returns the ones the secure store did not take.
    @discardableResult
    public func migrate(_ names: [String]) -> [String] {
        let old = names.compactMap { name in plain.plainString(name).map { (name, clean($0)) } }
        // Proven when another build wrote them and every one is still there.
        if !proven, let writer = plain.plainString(Self.writtenBy), writer != build,
           !old.isEmpty, old.allSatisfy({ secure.read($0.0) == $0.1 }) {
            plain.setPlain("1", for: Self.provenFlag)
        }
        // While not proven, what is already there is left alone, so the writing build is kept.
        return old.filter { name, value in
            if !proven && secure.read(name) == value { return false }
            return !set(value, for: name)
        }.map { $0.0 }
    }

    private func clean(_ text: String) -> String {
        text.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
