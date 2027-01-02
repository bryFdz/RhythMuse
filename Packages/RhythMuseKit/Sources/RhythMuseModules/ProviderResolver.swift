import Foundation

public struct ProviderTimeout: Error, Equatable {}

public struct ProviderFailure: Sendable {
    public let id: String
    public let error: any Error
}

public struct Resolution<Value: Sendable>: Sendable {
    public let value: Value?
    public let provider: String?
    public let failures: [ProviderFailure]
}

// Asks providers one at a time in the user's order, so no call is made that is not needed.
// One that keeps failing is skipped for the rest of the session, without disabling it.
public actor ProviderResolver {
    private var streak: [String: Int] = [:]
    private let limit: Int
    private let timeout: Double

    public init(timeout: Double = 12, failureLimit: Int = 3) {
        self.timeout = timeout
        self.limit = failureLimit
    }

    public func isSkipped(_ id: String) -> Bool { (streak[id] ?? 0) >= limit }

    public func reset() { streak = [:] }

    // The first answer that is good enough wins. A weaker one is held in reserve while later
    // providers are asked: `rank` says how good it is, `ideal` is where asking stops.
    public func best<Module: Sendable, Value: Sendable>(
        _ providers: [(id: String, module: Module)],
        ideal: Int = 1,
        rank: @Sendable (Value) -> Int = { _ in 1 },
        ask: @escaping @Sendable (Module) async throws -> Value?
    ) async throws -> Resolution<Value> {
        var reserve: (value: Value, id: String, rank: Int)?
        var failures: [ProviderFailure] = []
        for provider in providers where !isSkipped(provider.id) {
            try Task.checkCancellation()
            do {
                let module = provider.module
                let answer = try await withDeadline(timeout) { try await ask(module) }
                streak[provider.id] = 0
                guard let answer else { continue }
                let score = rank(answer)
                if score > (reserve?.rank ?? 0) { reserve = (answer, provider.id, score) }
                if score >= ideal { break }
            } catch is CancellationError {
                throw CancellationError()
            } catch {
                streak[provider.id, default: 0] += 1
                failures.append(ProviderFailure(id: provider.id, error: error))
            }
        }
        return Resolution(value: reserve?.value, provider: reserve?.id, failures: failures)
    }

    // Adds up answers until there are enough, without repeating any.
    public func collect<Module: Sendable, Item: Sendable & Hashable>(
        _ providers: [(id: String, module: Module)],
        enough: Int,
        ask: @escaping @Sendable (Module) async throws -> [Item]
    ) async throws -> (items: [Item], failures: [ProviderFailure]) {
        var items: [Item] = []
        var seen = Set<Item>()
        var failures: [ProviderFailure] = []
        for provider in providers where !isSkipped(provider.id) {
            try Task.checkCancellation()
            if items.count >= enough { break }
            do {
                let module = provider.module
                let found = try await withDeadline(timeout) { try await ask(module) }
                streak[provider.id] = 0
                items += found.filter { seen.insert($0).inserted }
            } catch is CancellationError {
                throw CancellationError()
            } catch {
                streak[provider.id, default: 0] += 1
                failures.append(ProviderFailure(id: provider.id, error: error))
            }
        }
        return (items, failures)
    }
}

// Returns when the time is up even if the work ignores cancellation.
func withDeadline<Value: Sendable>(_ seconds: Double,
                                   _ work: @escaping @Sendable () async throws -> Value) async throws -> Value {
    let box = FirstResult<Value>()
    let job = Task {
        do { box.finish(.success(try await work())) } catch { box.finish(.failure(error)) }
    }
    let clock = Task {
        try? await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))
        if !Task.isCancelled {
            box.finish(.failure(ProviderTimeout()))
            job.cancel()
        }
    }
    defer { clock.cancel() }
    return try await withTaskCancellationHandler {
        try await box.value()
    } onCancel: {
        job.cancel()
        box.finish(.failure(CancellationError()))
    }
}

private final class FirstResult<Value: Sendable>: @unchecked Sendable {
    private let lock = NSLock()
    private var result: Result<Value, any Error>?
    private var waiting: CheckedContinuation<Value, any Error>?

    func finish(_ new: Result<Value, any Error>) {
        lock.lock()
        guard result == nil else { return lock.unlock() }
        result = new
        let continuation = waiting
        waiting = nil
        lock.unlock()
        continuation?.resume(with: new)
    }

    func value() async throws -> Value {
        try await withCheckedThrowingContinuation { continuation in
            lock.lock()
            if let result {
                lock.unlock()
                continuation.resume(with: result)
            } else {
                waiting = continuation
                lock.unlock()
            }
        }
    }
}
