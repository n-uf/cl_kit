// AgentUsageExchange · "look again": what each program posts to the others of this user after it wrote a record, and hears from
// them. A lost notice does no harm, as every look goes to the files.
//
// The name begins with the app's prefix, so a check with a prefix of its own neither hears the running apps nor is heard by them.

import Foundation
import os

final class ChangeNotices: Sendable {
    private struct Listener {
        let continuation: AsyncStream<SeatKey>.Continuation
        let observer: any NSObjectProtocol
    }
    private struct State {
        var next = 0
        var listeners: [Int: Listener] = [:]
        /// The seats this program has asked about: a notice that names none (an earlier version's) may be about any of them.
        var asked: Set<SeatKey> = []
        var closed = false
    }
    let name: Notification.Name
    private let state = OSAllocatedUnfairLock(uncheckedState: State())

    init(prefix: String) { name = Notification.Name(prefix + ".agent-usage.changed") }
    deinit { close() }

    func asked(_ seat: SeatKey) { state.withLock { _ = $0.asked.insert(seat) } }

    func post(_ seat: SeatKey) {
        DistributedNotificationCenter.default().postNotificationName(name, object: seat.rawValue, userInfo: nil, deliverImmediately: true)
    }

    /// The seats whose records changed, from now on. It ends with `close`, or when nobody reads it any more.
    func stream() -> AsyncStream<SeatKey> {
        // (one that isn't read keeps the newest: an older notice says nothing a look at the files doesn't)
        let (stream, continuation) = AsyncStream.makeStream(of: SeatKey.self, bufferingPolicy: .bufferingNewest(256))
        let center = DistributedNotificationCenter.default()
        let observer = center.addObserver(forName: name, object: nil, queue: nil) { [weak self] notice in
            // any program can post: only a seat's key is taken from it
            guard let said = notice.object else { self?.seats.forEach { continuation.yield($0) }; return }
            if let seat = (said as? String).flatMap(SeatKey.init(rawValue:)) { continuation.yield(seat) }
        }
        let id = state.withLockUnchecked { s -> Int? in
            if s.closed { return nil }
            s.next += 1
            s.listeners[s.next] = Listener(continuation: continuation, observer: observer)
            return s.next
        }
        guard let id else { center.removeObserver(observer); continuation.finish(); return stream }
        continuation.onTermination = { [weak self] _ in self?.drop(id) }
        return stream
    }

    private var seats: Set<SeatKey> { state.withLock { $0.asked } }

    private func drop(_ id: Int) {
        guard let l = state.withLockUnchecked({ $0.listeners.removeValue(forKey: id) }) else { return }
        DistributedNotificationCenter.default().removeObserver(l.observer)
    }

    func close() {
        let all = state.withLockUnchecked { s in defer { s.listeners = [:]; s.closed = true }; return Array(s.listeners.values) }
        for l in all { DistributedNotificationCenter.default().removeObserver(l.observer); l.continuation.finish() }
    }
}
