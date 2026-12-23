// AgentUsageExchange · where blocking calls run: a serial queue of their own, awaited. The library's calls read files, wait for a
// lock and start programs; on Swift's shared pool each would take a thread that everyone else's tasks need.

import Foundation
import os

package final class BlockingIO: Sendable {
    private let queue: DispatchQueue

    package init(_ label: String) { queue = DispatchQueue(label: label, qos: .utility) }

    /// Runs `work` when those before it are done. Cancelled before its turn, it isn't run (`CancellationError`); once it has begun
    /// it ends by itself, and its answer counts.
    package func run<T: Sendable>(_ work: @escaping @Sendable () throws -> T) async throws -> T {
        let dropped = OSAllocatedUnfairLock(initialState: false)
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (c: CheckedContinuation<T, any Error>) in
                queue.async {
                    if dropped.withLock({ $0 }) { c.resume(throwing: CancellationError()) } else { c.resume(with: Result(catching: work)) }
                }
            }
        } onCancel: { dropped.withLock { $0 = true } }
    }
}
