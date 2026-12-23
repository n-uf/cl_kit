// Runs · a running program: one that keeps running and is talked to (a chat's `claude`). Started once, written to, read as
// it writes (each chunk of its output and of its errors handed over in order, off the main thread), and told when it has
// ended. A program that dies never takes the caller with it: writes to a closed pipe fail quietly (SIGPIPE is ignored).
// Stopping it closes its input, asks it to end (SIGTERM) and kills it (SIGKILL) if it hasn't within the grace, without
// blocking the caller.
//
// Nothing here waits on a thread: the pipes are read and written by DispatchIO, the end comes from the kernel (a process
// source, NOTE_EXIT). It is heard two ways: as one stream of events (`events()`), or through the callbacks (`start()`).

import Foundation
import os

/// What happens to a running program, in the order `RunningProgram.events()` tells it: started first; its output in order, then
/// `outputEnded`; its errors in order among those; `exited` last.
public enum ProcessEvent: Equatable, Sendable {
    case started(pid: pid_t)
    case output(Data)
    case errors(Data)
    /// Its output closed (not its own end: see `RunningProgram.onOutput`).
    case outputEnded
    /// Its exit status, or the signal that ended it (`signaled`).
    case exited(status: Int32, signaled: Bool)
}

/// Why a program didn't start.
public enum StartError: Error, Equatable, Sendable {
    /// The system's reason (`errno`): not there, not a program, no more processes.
    case couldNotStart(code: Int32)
    /// One RunningProgram is one run: it was started before.
    case alreadyStarted
}

public final class RunningProgram: Sendable {
    public let program: Program

    private struct State {
        var onOutput: @Sendable (Data?) -> Void = { _ in }
        var onErrors: @Sendable (Data) -> Void = { _ in }
        var onExit: @Sendable (Int32, Bool) -> Void = { _, _ in }
        var onTermination: @Sendable (Int32, Bool) -> Void = { _, _ in }
        var errorsSettle: TimeInterval = 0.05

        var begun = false
        /// 0 until it runs.
        var pid: pid_t = 0
        /// How it ended, once it was reaped: from then on its pid may be someone else's.
        var end: (status: Int32, signaled: Bool)?
        var input: DispatchIO?
        var stopping = false
        var stopOnceStarted: TimeInterval?
        var outputEnded = false, errorsEnded = false
        var settling = false, exitTold = false

        var running: Bool { pid > 0 && end == nil }
    }

    private let state = OSAllocatedUnfairLock(uncheckedState: State())

    /// `program`'s executable, arguments, environment and folder are used (its input, timeout and caps aren't: it keeps
    /// running until it ends or is stopped).
    public init(_ program: Program) { self.program = program }

    // MARK: the callbacks (set them before `start`)

    /// Each chunk of what it prints, in order, on a background queue; then once with nil at its end. The end of its
    /// output, not of the process: a child or grandchild it started that still holds the output open keeps it open
    /// until it lets go, after the program itself has ended (`onTermination` comes then). The next chunk is read once this
    /// returns, so a slow reader holds the program up rather than filling memory.
    @preconcurrency public var onOutput: @Sendable (Data?) -> Void {
        get { state.withLockUnchecked { $0.onOutput } }
        set { state.withLockUnchecked { $0.onOutput = newValue } }
    }
    /// Each chunk of what it writes to its errors, in order, on a background queue.
    @preconcurrency public var onErrors: @Sendable (Data) -> Void {
        get { state.withLockUnchecked { $0.onErrors } }
        set { state.withLockUnchecked { $0.onErrors = newValue } }
    }
    /// Its end, after its output ended (status, ended by a signal), on a background queue: so not before whatever holds
    /// its output open lets go (see `onOutput`; `onTermination` hears the process's own end). The last call of all.
    @preconcurrency public var onExit: @Sendable (Int32, Bool) -> Void {
        get { state.withLockUnchecked { $0.onExit } }
        set { state.withLockUnchecked { $0.onExit = newValue } }
    }
    /// Its end as the process ends (status, ended by a signal), whether or not its output has ended (something it started
    /// may still hold its output open), on a background queue.
    @preconcurrency public var onTermination: @Sendable (Int32, Bool) -> Void {
        get { state.withLockUnchecked { $0.onTermination } }
        set { state.withLockUnchecked { $0.onTermination = newValue } }
    }
    /// After it and its output ended, how long to wait at most for the end of its errors before `onExit` (they come on their
    /// own pipe, which something it started may hold open).
    public var errorsSettle: TimeInterval {
        get { state.withLockUnchecked { $0.errorsSettle } }
        set { state.withLockUnchecked { $0.errorsSettle = newValue } }
    }

    public var isRunning: Bool { state.withLockUnchecked { $0.running } }
    /// Its pid, also after it ended (0: it never started).
    public var pid: Int32 { state.withLockUnchecked { $0.pid } }

    // MARK: starting it

    /// Starts it and tells what happens as one stream, ending after `exited`; the stream throws a `StartError` when it can't
    /// start. It takes the callbacks' place: use one or the other. A reader that stops early (its task cancelled, the
    /// loop left) stops the program, `grace` seconds between asking and killing. What isn't read yet is kept in memory. Asked for
    /// again, or after `start`, the stream throws `alreadyStarted` and the run that is on goes on as it was, still telling whoever
    /// it told.
    public func events(outputQoS: DispatchQoS.QoSClass = .userInitiated, grace: TimeInterval = 1) -> AsyncThrowingStream<ProcessEvent, Error> {
        AsyncThrowingStream { told in
            do {
                try claim { s in
                    s.onOutput = { chunk in told.yield(chunk.map { .output($0) } ?? .outputEnded) }
                    s.onErrors = { told.yield(.errors($0)) }
                    s.onExit = { status, signaled in
                        told.yield(.exited(status: status, signaled: signaled))
                        told.finish()
                    }
                }
                told.onTermination = { why in if case .cancelled = why { self.stop(grace: grace) } }
                try launch(outputQoS) { told.yield(.started(pid: $0)) }
            } catch {
                told.finish(throwing: error)
            }
        }
    }

    /// Starts it; throws a `StartError` when it can't start.
    public func start(outputQoS: DispatchQoS.QoSClass = .userInitiated) throws {
        try claim { _ in }
        try launch(outputQoS) { _ in }
    }

    /// Takes this object's one run, and sets who hears it in the same step: a second caller changes nothing of the first one's.
    private func claim(_ set: (inout State) -> Void) throws {
        let mine = state.withLockUnchecked { s in
            guard !s.begun else { return false }
            s.begun = true
            set(&s)
            return true
        }
        if !mine { throw StartError.alreadyStarted }
    }

    /// Starts the run just claimed. `started` is told the pid before anything else is.
    private func launch(_ outputQoS: DispatchQoS.QoSClass, started: (pid_t) -> Void) throws {
        signal(SIGPIPE, SIG_IGN)
        let child = try Spawned.start(program, input: true, output: true, errors: true)
        let outputQueue = DispatchQueue(label: "cl_kit.runs.output", qos: DispatchQoS(qosClass: outputQoS, relativePriority: 0))
        let errorsQueue = DispatchQueue(label: "cl_kit.runs.errors", qos: .utility)
        let input = DispatchIO(type: .stream, fileDescriptor: child.input, queue: errorsQueue) { _ in close(child.input) }
        state.withLockUnchecked { $0.pid = child.pid; $0.input = input }
        started(child.pid)

        Self.read(child.output, on: outputQueue, each: { self.onOutput($0) }) {
            self.onOutput(nil)
            self.state.withLockUnchecked { $0.outputEnded = true }
            self.tellExit(on: outputQueue)
        }
        Self.read(child.errors, on: errorsQueue, each: { self.onErrors($0) }) {
            self.state.withLockUnchecked { $0.errorsEnded = true }
            self.tellExit(on: outputQueue)
        }
        // its end, from the kernel; asked once more right after the source is set up, for one that ended before it was. Whichever
        // notices first lets go of the source, which holds this object through its handler
        let endQueue = DispatchQueue(label: "cl_kit.runs.end", qos: .userInitiated), once = Once()
        let source = DispatchSource.makeProcessSource(identifier: child.pid, eventMask: .exit, queue: endQueue)
        @Sendable func over() {
            guard once.first() else { return }
            source.setEventHandler(handler: nil)
            source.cancel()
            self.ended(outputQueue)
        }
        source.setEventHandler { over() }
        source.resume()
        endQueue.async { if Runner.ended(child.pid) { over() } }
        if let grace = state.withLockUnchecked({ $0.stopOnceStarted }) { end(grace: grace) }
    }

    /// The process has ended: reaped, its input closed (something it started may hold the other end), and told. Called once.
    private func ended(_ outputQueue: DispatchQueue) {
        let pid = self.pid
        var told: (tell: @Sendable (Int32, Bool) -> Void, end: (status: Int32, signaled: Bool))?
        repeat {
            // (waited for outside the lock, so nobody asking or writing meanwhile is held up; it stays unreaped, its pid its own)
            Runner.awaitEnd(pid)
            told = state.withLockUnchecked { s in
                // (under the lock: no signal can be sent between the reaping and the note of it, to a pid given to someone else)
                guard let end = Runner.reapedNow(pid) else { return nil }
                s.end = end
                return (s.onTermination, end)
            }
        } while told == nil
        takeInput()?.close(flags: .stop)
        guard let told else { return }
        told.tell(told.end.status, told.end.signaled)
        tellExit(on: outputQueue)
    }

    /// Tells `onExit`, once: when the process and its output have ended, and its errors too or `errorsSettle` has passed.
    private func tellExit(on queue: DispatchQueue, settled: Bool = false) {
        enum Next { case nothing, wait(TimeInterval), tell(@Sendable (Int32, Bool) -> Void, Int32, Bool) }
        let next = state.withLockUnchecked { s -> Next in
            guard !s.exitTold, s.outputEnded, let end = s.end else { return .nothing }
            guard s.errorsEnded || settled else {
                defer { s.settling = true }
                return s.settling ? .nothing : .wait(min(max(0, s.errorsSettle), 5))
            }
            s.exitTold = true
            // nothing more is told: what the callbacks hold is let go
            defer { s.onOutput = { _ in }; s.onErrors = { _ in }; s.onExit = { _, _ in }; s.onTermination = { _, _ in } }
            return .tell(s.onExit, end.status, end.signaled)
        }
        switch next {
        case .nothing: return
        case .wait(let t): queue.asyncAfter(deadline: .now() + t) { self.tellExit(on: queue, settled: true) }
        case .tell(let tell, let status, let signaled): queue.async { tell(status, signaled) }
        }
    }

    /// The most read at once: the next piece is asked for once this one has been handed over.
    private static let piece = 65536

    /// Reads `fd` to its end (or an error, taken as its end), handing over what is there as soon as some is.
    private static func read(_ fd: Int32, on queue: DispatchQueue, each: @escaping @Sendable (Data) -> Void, end: @escaping @Sendable () -> Void) {
        let io = DispatchIO(type: .stream, fileDescriptor: fd, queue: queue) { _ in close(fd) }
        io.setLimit(lowWater: 1)
        next(io, queue, each, end)
    }

    private static func next(_ io: DispatchIO, _ queue: DispatchQueue, _ each: @escaping @Sendable (Data) -> Void, _ end: @escaping @Sendable () -> Void) {
        let got = OSAllocatedUnfairLock(initialState: 0)
        io.read(offset: 0, length: piece, queue: queue) { done, data, error in
            if let data, !data.isEmpty {
                got.withLock { $0 += data.count }
                each(Data(data))
            }
            guard done else { return }
            // a whole piece: there may be more; less than one: its end
            if error == 0, got.withLock({ $0 }) >= piece { next(io, queue, each, end) } else { io.close(); end() }
        }
    }

    // MARK: talking to it, ending it

    /// Writes to its input, in the order of the calls, without waiting for it to be read. False when the program is gone or
    /// being stopped, or its input is closed (true: it was handed over; a program that ends before reading it never does).
    @discardableResult
    public func write(_ data: Data) -> Bool {
        let bytes = data.withUnsafeBytes { DispatchData(bytes: $0) }
        return state.withLockUnchecked { s in
            guard s.running, !s.stopping, let input = s.input else { return false }
            input.write(offset: 0, data: bytes, queue: .global(qos: .utility)) { [weak self] _, _, error in
                if error != 0 { self?.closeInput() }                             // (it closed its input: no later write is taken)
            }
            return true
        }
    }

    /// Closes its input only, once what was written has gone (a program reading to the end of its input ends by itself then);
    /// nothing more is written. `stop` still ends it afterwards.
    public func closeInput() { takeInput()?.close() }

    private func takeInput() -> DispatchIO? {
        state.withLockUnchecked { s in defer { s.input = nil }; return s.input }
    }

    /// Ends it: closes its input, asks it to end (SIGTERM), and kills it (SIGKILL) if it is still running `grace` seconds
    /// later. Returns at once; the kill keeps what it needs, so the caller may let go of this object right away.
    /// Nothing before it was started, after it ended, or a second time.
    public func stop(grace: TimeInterval) {
        let now = state.withLockUnchecked { s in
            guard s.begun, !s.stopping, s.end == nil else { return false }
            s.stopping = true
            // (asked while it is being started, from another thread: `launch` does it once there is something to stop)
            if s.pid == 0 { s.stopOnceStarted = grace }
            return s.pid != 0
        }
        if now { end(grace: grace) }
    }

    private func end(grace: TimeInterval) {
        takeInput()?.close(flags: .stop)
        send(SIGTERM)
        DispatchQueue.global().asyncAfter(deadline: .now() + max(0, grace)) { self.send(SIGKILL) }
    }

    /// Signals it, only while it is ours to signal (not reaped).
    private func send(_ sig: Int32) { state.withLockUnchecked { s in if s.running { kill(s.pid, sig) } } }
}
