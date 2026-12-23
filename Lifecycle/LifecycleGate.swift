// AppLifecycle · the gate every background writer goes through, so that an app can stop all of them for good and only then
// remove what they write.
//
// The trouble it ends: a folder is moved to the Trash while a writer is half-way, and the writer makes it again. So removal has
// two steps, never mixed: `drain` closes the gate (no write begins any more), cancels the ones under way and waits until the
// last has returned; only then is anything removed.

import Foundation

public actor LifecycleGate {
    public enum Phase: Equatable, Sendable { case open, draining, drained }

    /// A write asked for after the gate began to close: it was not begun.
    public struct Closed: Error, Equatable, Sendable { public init() {} }

    public private(set) var phase = Phase.open
    private var running: [UInt64: @Sendable () -> Void] = [:]
    private var next: UInt64 = 0
    private var waiting: [CheckedContinuation<Void, Never>] = []

    public init() {}

    /// Runs a write, unless the gate is closing or closed (`Closed`, and `body` isn't called). Its task is cancelled when the
    /// gate begins to close, or when the caller's is: a long one asks `Task.checkCancellation()` between its files. The
    /// gate counts it as over only when `body` has returned: everything a write does must be done by then (no task or queue
    /// of its own left behind).
    public func write<T: Sendable>(_ body: @escaping @Sendable () async throws -> T) async throws -> T {
        guard phase == .open else { throw Closed() }
        next += 1
        let id = next
        let task = Task { try await body() }
        running[id] = { task.cancel() }
        let result = await withTaskCancellationHandler { await task.result } onCancel: { task.cancel() }
        running[id] = nil
        if running.isEmpty { settle() }
        return try result.get()
    }

    /// Closes the gate for good: no write begins from here on, the ones under way are cancelled, and this returns when the last
    /// has ended. Asked again, or by several at once, each returns when that is so. Never from inside a `write` of this gate: it
    /// would wait for itself.
    public func drain() async {
        if phase == .open {
            phase = .draining
            running.values.forEach { $0() }
            if running.isEmpty { settle() }
        }
        if phase == .drained { return }
        await withCheckedContinuation { waiting.append($0) }
    }

    private func settle() {
        guard phase == .draining else { return }
        phase = .drained
        waiting.forEach { $0.resume() }
        waiting = []
    }
}
