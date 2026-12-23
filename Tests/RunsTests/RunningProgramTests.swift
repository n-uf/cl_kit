import Foundation
import Testing
import os
@testable import Runs

private func sh(_ script: String) -> Program { Program("/bin/sh", ["-c", script], timeout: .infinity) }
private func text(_ d: Data) -> String { String(decoding: d, as: UTF8.self) }

/// A stream read to its end: what came, by kind.
private struct Heard { var events: [ProcessEvent] = []
    var output: Data { events.reduce(into: Data()) { if case .output(let d) = $1 { $0.append(d) } } }
    var errors: Data { events.reduce(into: Data()) { if case .errors(let d) = $1 { $0.append(d) } } }
}
private func hear(_ s: AsyncThrowingStream<ProcessEvent, Error>) async throws -> Heard {
    var h = Heard()
    for try await e in s { h.events.append(e) }
    return h
}

@Suite(.timeLimit(.minutes(2))) struct RunningProgramTests {
    @Test func tellsAWholeRunInOrder() async throws {
        let r = RunningProgram(sh("echo out; echo err >&2; exit 3"))
        let h = try await hear(r.events())
        #expect(h.events.first == .started(pid: r.pid) && r.pid > 0)
        #expect(text(h.output) == "out\n" && text(h.errors) == "err\n")
        #expect(h.events.last == .exited(status: 3, signaled: false) && !r.isRunning)
        let ended = try #require(h.events.firstIndex(of: .outputEnded)), lastOut = try #require(h.events.lastIndex { if case .output = $0 { true } else { false } })
        #expect(lastOut < ended && h.events.filter { $0 == .outputEnded }.count == 1)
    }

    @Test func aConversation() async throws {
        let r = RunningProgram(Program("/bin/cat", timeout: .infinity))
        var got = Data(), status: Int32?
        for try await e in r.events() {
            switch e {
            case .started: #expect(r.write(Data("one\n".utf8)) && r.write(Data("two\n".utf8)))
            case .output(let d):
                got += d
                if text(got) == "one\ntwo\n" { r.closeInput(); #expect(!r.write(Data("x".utf8))) }
            case .exited(let s, _): status = s
            default: break
            }
        }
        #expect(text(got) == "one\ntwo\n" && status == 0)
    }

    /// Far more than a pipe holds, both ways, whole and in order; writing it never waits for the reader.
    @Test func carriesMuchBothWays() async throws {
        let r = RunningProgram(Program("/bin/cat", timeout: .infinity))
        let sent = Data((0..<3_000_000).map { UInt8(truncatingIfNeeded: $0 &* 7 &+ $0 >> 9) })
        var got = Data()
        got.reserveCapacity(sent.count)
        for try await e in r.events() {
            if case .started = e {
                let t = ContinuousClock.now
                for i in stride(from: 0, to: sent.count, by: 100_000) { #expect(r.write(sent[i..<min(i + 100_000, sent.count)])) }
                r.closeInput()
                #expect(ContinuousClock.now - t < .seconds(1))
            }
            if case .output(let d) = e { got += d }
        }
        #expect(got == sent)
    }

    @Test func oneThatCannotStart() async {
        let r = RunningProgram(Program("/no/such/program", timeout: .infinity))
        await #expect(throws: StartError.couldNotStart(code: ENOENT)) { _ = try await hear(r.events()) }
        #expect(!r.isRunning && r.pid == 0 && !r.write(Data("x".utf8)))
        #expect(throws: StartError.alreadyStarted) { try r.start() }
        r.stop(grace: 0)
    }

    @Test func oneThatIgnoresTheAskIsKilled() async throws {
        let r = RunningProgram(sh("trap '' TERM; echo ready; while :; do sleep 0.05; done"))
        var last: ProcessEvent?
        for try await e in r.events() {
            if case .output = e { r.stop(grace: 0.2); r.stop(grace: 0) }              // (the second stop changes nothing)
            last = e
        }
        #expect(last == .exited(status: SIGKILL, signaled: true))
    }

    @Test func aReaderThatLeavesStopsTheProgram() async throws {
        let r = RunningProgram(sh("echo ready; exec sleep 60"))
        let reading = Task { for try await e in r.events(grace: 0.2) { if case .output = e { break } } }
        try await reading.value
        let pid = r.pid, end = ContinuousClock.now + .seconds(5)
        while r.isRunning, ContinuousClock.now < end { try await Task.sleep(for: .milliseconds(10)) }
        #expect(!r.isRunning && kill(pid, 0) != 0)
        // and by its task's cancellation
        let q = RunningProgram(sh("exec sleep 60")), waiting = Task { _ = try await hear(q.events(grace: 0.2)) }
        while q.pid == 0 { try await Task.sleep(for: .milliseconds(5)) }
        waiting.cancel()
        _ = await waiting.result
        let later = ContinuousClock.now + .seconds(5)
        while q.isRunning, ContinuousClock.now < later { try await Task.sleep(for: .milliseconds(10)) }
        #expect(!q.isRunning)
    }

    /// Asked to stop from another thread at any moment of its start, it stops: the ask is never lost.
    @Test func aStopDuringTheStartIsKept() async throws {
        for _ in 0..<40 {
            let r = RunningProgram(sh("exec sleep 60")), stopper = Task.detached { while !Task.isCancelled { r.stop(grace: 0.2); await Task.yield() } }
            try r.start()
            let end = ContinuousClock.now + .seconds(5)
            while r.isRunning, ContinuousClock.now < end { try await Task.sleep(for: .milliseconds(2)) }
            stopper.cancel()
            #expect(!r.isRunning && !r.write(Data("x".utf8)))
        }
    }

    /// A child left behind holding only the errors open keeps the end waiting for `errorsSettle` and no longer.
    @Test func errorsHeldOpenAreNotWaitedForLong() async throws {
        let r = RunningProgram(sh("sleep 3 >/dev/null & exit 4"))
        r.errorsSettle = 0.1
        let t = ContinuousClock.now
        #expect(try await hear(r.events()).events.last == .exited(status: 4, signaled: false))
        #expect(ContinuousClock.now - t < .seconds(2))
    }

    /// Many at once, each told its own end exactly once, none left running or unreaped.
    @Test func manyAtOnce() async throws {
        try await withThrowingTaskGroup(of: Void.self) { g in
            for i in 0..<40 {
                g.addTask {
                    let r = RunningProgram(sh("echo \(i); exit \(i)")), h = try await hear(r.events())
                    #expect(text(h.output) == "\(i)\n" && h.events.last == .exited(status: Int32(i), signaled: false))
                    #expect(h.events.filter { if case .exited = $0 { true } else { false } }.count == 1 && kill(r.pid, 0) != 0)
                }
            }
            try await g.waitForAll()
        }
    }

    /// Waits for `done`, 5 seconds at most.
    private func until(_ done: () -> Bool) async throws -> Bool {
        let end = ContinuousClock.now + .seconds(5)
        while !done(), ContinuousClock.now < end { try await Task.sleep(for: .milliseconds(2)) }
        return done()
    }

    /// One that ends at once may be noticed before its process source tells: either way nothing keeps the object once it is over.
    @Test func aFastEndLetsGoOfEverything() async throws {
        func begun(_ p: Program) throws -> () -> Bool {
            let r = RunningProgram(p)
            try r.start()
            return { [weak r] in r == nil }
        }
        for i in 0..<100 { #expect(try await until(try begun(Program("/usr/bin/true", timeout: .infinity))), "run \(i) is still held") }
        for i in 0..<20 { #expect(try await until(try begun(sh("echo out; echo err >&2; exit 1"))), "run \(i) is still held") }
    }

    /// Its input closes with its own end, though nobody closed it and the object is kept: what it left behind reading that input
    /// (a copy of it: a background job's own is /dev/null) comes to its end.
    @Test func itsInputClosesWhenItEnds() async throws {
        let mark = NSTemporaryDirectory() + "runs-" + UUID().uuidString
        defer { try? FileManager.default.removeItem(atPath: mark) }
        let r = RunningProgram(sh("exec 3<&0; (cat <&3; : > '\(mark)') >/dev/null 2>&1 & exit 0"))
        try r.start()
        #expect(try await until { FileManager.default.fileExists(atPath: mark) })
        withExtendedLifetime(r) { #expect(!$0.isRunning && !$0.write(Data("x".utf8))) }
    }

    /// A second caller is refused and changes nothing for the first: its events all come, and the second one's end stops nothing.
    @Test func aSecondStreamTakesNothingFromTheFirst() async throws {
        let r = RunningProgram(Program("/bin/cat", timeout: .infinity)), first = r.events()
        await #expect(throws: StartError.alreadyStarted) { _ = try await hear(r.events()) }
        let left = Task { try await hear(r.events(grace: 0)) }
        left.cancel()
        _ = await left.result
        #expect(throws: StartError.alreadyStarted) { try r.start() }
        #expect(r.write(Data("still here".utf8)))
        r.closeInput()
        let h = try await hear(first)
        #expect(h.events.first == .started(pid: r.pid) && text(h.output) == "still here" && h.events.last == .exited(status: 0, signaled: false))
    }

    /// Waiting for an end leaves the child unreaped, its pid its own; the reaping never waits.
    @Test func theEndIsWaitedForBeforeItIsReaped() throws {
        let slow = try Spawned.start(sh("exec sleep 60"), input: false, output: false, errors: false).pid
        #expect(Runner.reapedNow(slow) == nil)
        kill(slow, SIGKILL)
        Runner.awaitEnd(slow)
        #expect(Runner.leader(slow) == .ended && kill(slow, 0) == 0)
        let end = try #require(Runner.reapedNow(slow))
        #expect(end == (SIGKILL, true) && Runner.leader(slow) == .gone)
        Runner.awaitEnd(slow)                                                         // (gone: at once)
    }

    @Test func getsNothingOfTheCallersDescriptors() async throws {
        let fd = open("/dev/null", O_RDONLY)                                          // (not close-on-exec, as a careless caller leaves one)
        defer { close(fd) }
        let h = try await hear(RunningProgram(sh("[ -e /dev/fd/\(fd) ] && echo leaked; true")).events())
        #expect(h.output.isEmpty)
    }
}

@Suite(.timeLimit(.minutes(1))) struct ExitWatchTests {
    @Test func tellsEachEndOnce() async throws {
        let told = OSAllocatedUnfairLock(initialState: [pid_t]())
        let w = ExitWatch(queue: DispatchQueue(label: "exits")) { pid in told.withLock { $0.append(pid) } }
        let a = RunningProgram(sh("exec sleep 60")), b = RunningProgram(sh("exec sleep 60")), gone = RunningProgram(sh("exit 0"))
        try a.start(); try b.start()
        _ = try await hear(gone.events())
        w.watch([a.pid, b.pid, gone.pid])
        func until(_ n: Int) async throws { let end = ContinuousClock.now + .seconds(5); while told.withLock({ $0.count }) < n, ContinuousClock.now < end { try await Task.sleep(for: .milliseconds(5)) } }
        try await until(1)
        #expect(told.withLock { $0 } == [gone.pid], "one gone before the watch is told too")
        a.stop(grace: 1)
        try await until(2)
        #expect(told.withLock { $0 } == [gone.pid, a.pid])
        w.watch([])                                                                   // let go: b's end isn't told
        b.stop(grace: 1)
        try await Task.sleep(for: .milliseconds(200))
        #expect(told.withLock { $0.count } == 2)
        w.stop()
    }
}
