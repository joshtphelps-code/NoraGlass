import Foundation

/// Cleanup may suspend even after cancellation. A verified setup is committed only once cleanup has ended
/// and the task is still allowed to complete. The synchronous commit has no suspension point.
func commitSetupAfterCleanup<Value: Sendable>(stop: @Sendable () async -> Void,
                                             commit: @Sendable () throws -> Value) async throws -> Value {
    await stop()
    try Task.checkCancellation()
    return try commit()
}

/// Cancels a setup's delayed screen transition when navigation or a newer run replaces it.
/// The predicate is checked after the wait, so returning to another screen cannot publish an old success.
@MainActor
public final class SetupCompletionDelay {
    private var generation = 0
    private var pending: Task<Void, Never>?

    public init() {}

    public func cancel() {
        generation &+= 1
        pending?.cancel()
        pending = nil
    }

    @discardableResult
    public func schedule(after wait: @escaping @Sendable () async throws -> Void,
                         when isCurrent: @escaping @MainActor () -> Bool,
                         perform: @escaping @MainActor () -> Void) -> Task<Void, Never> {
        cancel()
        let generation = generation
        let task = Task { @MainActor [weak self] in
            do { try await wait() } catch { return }
            guard let self, generation == self.generation else { return }
            self.pending = nil
            guard !Task.isCancelled, isCurrent() else { return }
            perform()
        }
        pending = task
        return task
    }
}
