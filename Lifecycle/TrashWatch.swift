// AppLifecycle · the trash watch: whether an app has really gone from its place, before anything asks what to do with what
// belongs to it.
//
// An app that isn't in its place for a moment is usually being updated: the copy there goes and the new one comes, sometimes
// slowly. So a missing app starts a wait of 5 seconds of awake time (CLOCK_UPTIME_RAW: setting the clock, another time zone or
// a sleep moves nothing), and the wait ends by itself the moment the app is back. Only then is the person asked. Nothing here
// moves or removes a file, and what "in its place" means is the app's own (`gone`).

import Foundation
import os

/// The wait, as values in and a word out: no clock and no file of its own.
public struct TrashWatch: Equatable, Sendable {
    /// How long the app must stay away, in nanoseconds of awake time.
    public static let wait: UInt64 = 5_000_000_000

    public enum Step: Equatable, Sendable {
        /// The app is there: nothing to do.
        case idle
        /// Away, not yet for long enough.
        case waiting
        /// It came back while it was waited for.
        case back
        /// Away for the whole wait: ask.
        case ask
    }

    /// When it was first seen away; nil: it isn't.
    public private(set) var since: UInt64?
    public var isActive: Bool { since != nil }

    public init() {}

    public mutating func look(gone: Bool, uptime: UInt64) -> Step {
        guard gone else {
            defer { since = nil }
            return since == nil ? .idle : .back
        }
        // (a clock that only ever runs forward: one behind the start is another boot's, and the wait begins again)
        guard let from = since, uptime >= from else { since = uptime; return .waiting }
        return uptime - from >= Self.wait ? .ask : .waiting
    }

    /// Nanoseconds the Mac has been awake since it started.
    @Sendable public static func uptime() -> UInt64 { clock_gettime_nsec_np(CLOCK_UPTIME_RAW) }
}

/// The wait at work: `begin` it when the app seems gone (a file watch's word, a failed look); it looks twice a second until the app
/// is back or has been away for the whole wait, says which once, and is ready to begin again.
public final class TrashWatcher: Sendable {
    public enum Answer: Equatable, Sendable {
        /// It returned (an update, Put Back): go on as before.
        case back
        /// It stayed away: ask the person.
        case ask
    }

    private struct State {
        var watch = TrashWatch()
        var timer: (any DispatchSourceTimer)?
        var told: (@Sendable (Answer) -> Void)?
        /// Which wait this is, counting up with each `begin`: a look that began in an earlier one changes nothing.
        var generation: UInt64 = 0

        /// The wait is over: what it held, nil when there was none.
        mutating func finish(_ last: TrashWatch.Step = .idle) -> Ended? {
            guard let t = timer else { return nil }
            defer { watch = TrashWatch(); timer = nil; told = nil }
            return Ended(timer: t, told: told, last: last)
        }
    }
    /// A wait that is over, and what its last look said.
    private struct Ended { var timer: any DispatchSourceTimer; var told: (@Sendable (Answer) -> Void)?; var last: TrashWatch.Step }
    private let state = OSAllocatedUnfairLock(uncheckedState: State())
    private let queue: DispatchQueue
    private let every: TimeInterval
    private let uptime: @Sendable () -> UInt64
    private let gone: @Sendable () -> Bool

    /// `gone`: the app isn't in its place now; asked on `queue`, as the answer is told there.
    public init(queue: DispatchQueue = .main, every: TimeInterval = 0.5, uptime: @escaping @Sendable () -> UInt64 = TrashWatch.uptime,
                gone: @escaping @Sendable () -> Bool) {
        self.queue = queue; self.every = every; self.uptime = uptime; self.gone = gone
    }

    deinit { cancel() }

    /// Waiting now: whoever holds this reads and writes nothing of the app's meanwhile.
    public var isActive: Bool { state.withLockUnchecked { $0.timer != nil } }

    /// Starts the wait. Asked again while it waits it does nothing; when the app is there after all, `answer` is never called.
    public func begin(_ answer: @escaping @Sendable (Answer) -> Void) {
        let timer = DispatchSource.makeTimerSource(queue: queue)
        timer.schedule(deadline: .now(), repeating: every)
        let mine = state.withLockUnchecked { s -> UInt64? in
            guard s.timer == nil else { return nil }
            s.generation &+= 1
            s.timer = timer; s.told = answer; s.watch = TrashWatch()
            return s.generation
        }
        if let mine { timer.setEventHandler { [weak self] in self?.step(mine) } }
        timer.resume()
        if mine == nil { timer.cancel() }
    }

    /// Ends the wait without an answer.
    public func cancel() { state.withLockUnchecked { $0.finish() }?.timer.cancel() }

    /// One look of the wait `generation`. What it saw counts only while that wait is still on: cancelled meanwhile, and perhaps
    /// begun again, it says nothing about the new one.
    private func step(_ generation: UInt64) {
        guard state.withLockUnchecked({ $0.timer != nil && $0.generation == generation }) else { return }
        let gone = self.gone(), now = uptime()
        let done = state.withLockUnchecked { s -> Ended? in
            guard s.timer != nil, s.generation == generation else { return nil }
            let next = s.watch.look(gone: gone, uptime: now)
            return next == .waiting ? nil : s.finish(next)
        }
        guard let done else { return }
        done.timer.cancel()
        switch done.last {
        case .back: done.told?(.back)
        case .ask: done.told?(.ask)
        case .idle, .waiting: break
        }
    }
}
