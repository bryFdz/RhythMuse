import Foundation

// A JSON file that holds the user's data. The rule: a file that exists and cannot be read is
// never treated as empty and is never overwritten, until the user decides what to do with it.
public final class GuardedJSONFile<Value: Codable> {
    public enum Problem: Equatable {
        case unreadable(String)      // the system would not hand over the bytes
        case damaged(String)         // the bytes are there and are not what we expect
    }

    public enum Loaded {
        case missing                 // first run
        case value(Value)
        case failed(Problem)
    }

    public enum SaveError: Error, Equatable {
        case locked
    }

    public let url: URL
    public private(set) var problem: Problem?
    private var loadedOnce = false
    private let isPlausible: (Data) -> Bool
    private let fm: FileManager

    public init(url: URL, fileManager: FileManager = .default, isPlausible: @escaping (Data) -> Bool = { _ in true }) {
        self.url = url
        self.fm = fileManager
        self.isPlausible = isPlausible
    }

    // Saving is refused until a load has shown it is safe.
    public var canSave: Bool { loadedOnce && problem == nil }

    public var lastGoodURL: URL { url.appendingPathExtension("lastgood") }
    public var damagedCopyURL: URL { url.appendingPathExtension("damaged") }

    @discardableResult
    public func load() -> Loaded {
        loadedOnce = true
        let bytes: Data
        do {
            bytes = try Data(contentsOf: url)
        } catch let error as CocoaError where error.code == .fileReadNoSuchFile {
            problem = nil
            return .missing
        } catch {
            return fail(.unreadable(error.localizedDescription))
        }
        do {
            guard isPlausible(bytes) else { return keepCopy(of: bytes, reason: "unexpected contents") }
            let value = try JSONDecoder().decode(Value.self, from: bytes)
            problem = nil
            try? bytes.write(to: lastGoodURL, options: .atomic)
            return .value(value)
        } catch {
            return keepCopy(of: bytes, reason: String(describing: error))
        }
    }

    public func save(_ value: Value) throws {
        guard canSave else { throw SaveError.locked }
        try fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let bytes = try JSONEncoder().encode(value)
        try bytes.write(to: url, options: .atomic)
        try? bytes.write(to: lastGoodURL, options: .atomic)
    }

    // What is on disk now, so the user can export it.
    public func rawBytes() -> Data? { try? Data(contentsOf: url) }

    public var hasLastGood: Bool { fm.fileExists(atPath: lastGoodURL.path) }

    // Explicit user choice: go back to the last version that could be read.
    public func restoreLastGood() throws -> Value {
        let bytes = try Data(contentsOf: lastGoodURL)
        let value = try JSONDecoder().decode(Value.self, from: bytes)
        // Copied, not moved: if the write fails the file stays where it is, never missing.
        if fm.fileExists(atPath: url.path) { try fm.copyItem(at: url, to: freeName("damaged")) }
        try bytes.write(to: url, options: .atomic)
        loadedOnce = true
        problem = nil
        return value
    }

    // Explicit user choice: start over. The old file and the last good copy are kept beside it.
    public func startFresh() throws {
        if fm.fileExists(atPath: url.path) { try fm.moveItem(at: url, to: freeName("damaged")) }
        if hasLastGood { try fm.moveItem(at: lastGoodURL, to: freeName("previous")) }
        loadedOnce = true
        problem = nil
    }

    private func freeName(_ suffix: String) -> URL {
        var target = url.appendingPathExtension(suffix)
        var number = 2
        while fm.fileExists(atPath: target.path) {
            target = url.appendingPathExtension("\(suffix)\(number)")
            number += 1
        }
        return target
    }

    private func keepCopy(of bytes: Data, reason: String) -> Loaded {
        if (try? Data(contentsOf: damagedCopyURL)) != bytes {
            try? bytes.write(to: damagedCopyURL, options: .atomic)
        }
        return fail(.damaged(reason))
    }

    private func fail(_ found: Problem) -> Loaded {
        problem = found
        return .failed(found)
    }
}

public enum Plausible {
    // A tolerant decoder accepts any object, so ask for at least one key we know we wrote.
    public static func object(withAnyOf keys: [String]) -> (Data) -> Bool {
        { bytes in
            guard let found = (try? JSONSerialization.jsonObject(with: bytes)) as? [String: Any] else { return false }
            return keys.contains { found[$0] != nil }
        }
    }
}
