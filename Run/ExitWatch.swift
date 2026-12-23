// Runs · a watch on processes this program didn't start (a session's `claude`, a hook's helper): told by the kernel as each one
// ends (NOTE_EXIT), instead of asking every second whether it still runs.

import Foundation
import os

public final class ExitWatch: Sendable {
    private struct State { var sources: [pid_t: any DispatchSourceProcess] = [:]; var stopped = false }
    private let state = OSAllocatedUnfairLock(uncheckedState: State())
    private let queue: DispatchQueue
    private let onExit: @Sendable (pid_t) -> Void

    /// `onExit` is told each watched pid once, on `queue`, when its process ends or is found gone already. Another user's process
    /// can't be watched: nothing is told of it.
    public init(queue: DispatchQueue, onExit: @escaping @Sendable (pid_t) -> Void) { self.queue = queue; self.onExit = onExit }

    deinit { stop() }

    /// Watches exactly these: new ones are begun, the ones left out are let go.
    public func watch(_ pids: Set<pid_t>) {
        var released: [any DispatchSourceProcess] = [], begun: [pid_t] = []
        state.withLockUnchecked { s in
            guard !s.stopped else { return }
            for (pid, source) in s.sources where !pids.contains(pid) { released.append(source); s.sources[pid] = nil }
            for pid in pids where pid > 0 && s.sources[pid] == nil {
                let source = DispatchSource.makeProcessSource(identifier: pid, eventMask: .exit, queue: queue)
                source.setEventHandler { [weak self] in self?.ended(pid) }
                s.sources[pid] = source
                source.resume()
                begun.append(pid)
            }
        }
        released.forEach { $0.cancel() }
        // one that ended before its watch began
        for pid in begun where !ProcessTable.runs(pid) { queue.async { [weak self] in self?.ended(pid) } }
    }

    private func ended(_ pid: pid_t) {
        let source = state.withLockUnchecked { s in defer { s.sources[pid] = nil }; return s.sources[pid] }
        guard let source else { return }
        source.cancel()
        onExit(pid)
    }

    public func stop() {
        let all = state.withLockUnchecked { s in
            defer { s.sources = [:]; s.stopped = true }
            return Array(s.sources.values)
        }
        all.forEach { $0.cancel() }
    }
}
