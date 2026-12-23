import Foundation
import Testing
import os
@testable import AppLifecycle

/// A stand-in for the folder the writers write in: every write is a step begun and a step done, and one that comes after it was
/// sealed is counted.
private final class Store: Sendable {
    private struct State { var sealed = false, begun = 0, done = 0, late = 0 }
    private let state = OSAllocatedUnfairLock(initialState: State())
    func write() { state.withLock { $0.begun += 1; if $0.sealed { $0.late += 1 } } }
    func finished() { state.withLock { $0.done += 1; if $0.sealed { $0.late += 1 } } }
    func seal() { state.withLock { $0.sealed = true } }
    var late: Int { state.withLock { $0.late } }
    var open: Int { state.withLock { $0.begun - $0.done } }
}

@Suite(.timeLimit(.minutes(2))) struct LifecycleGateTests {
    @Test func passesWritesUntilItCloses() async throws {
        let g = LifecycleGate()
        #expect(try await g.write { 7 } == 7)
        struct Broken: Error {}
        await #expect(throws: Broken.self) { try await g.write { throw Broken() } }
        #expect(await g.phase == .open)
        await g.drain()
        #expect(await g.phase == .drained)
        let ran = OSAllocatedUnfairLock(initialState: false)
        await #expect(throws: LifecycleGate.Closed.self) { try await g.write { ran.withLock { $0 = true } } }
        #expect(!ran.withLock { $0 })
        await g.drain()                                                              // again: at once
    }

    @Test func aWriteUnderWayIsAskedToStopAndWaitedFor() async throws {
        let g = LifecycleGate(), done = OSAllocatedUnfairLock(initialState: false), begun = AsyncStream<Void>.makeStream()
        let writer = Task {
            try await g.write {
                begun.continuation.yield()
                while !Task.isCancelled { await Task.yield() }
                // (asked to stop, it still finishes the file it was at)
                try? await Task.detached { try await Task.sleep(for: .milliseconds(100)) }.value
                done.withLock { $0 = true }
            }
        }
        for await _ in begun.stream { break }
        await g.drain()
        #expect(done.withLock { $0 })
        try await writer.value
    }

    /// Writers of any number, length and temper, begun before, during and after a drain asked for by several: once a drain has
    /// returned, nothing is written any more, and no write is half-way.
    @Test func nothingIsWrittenAfterADrain() async {
        for round in 0..<60 {
            let g = LifecycleGate(), store = Store()
            await withTaskGroup(of: Void.self) { group in
                for i in 0..<30 {
                    group.addTask {
                        for _ in 0..<Int.random(in: 0...20) { await Task.yield() }
                        for _ in 0..<5 {
                            _ = try? await g.write {
                                for _ in 0..<Int.random(in: 1...6) {
                                    store.write()
                                    for _ in 0..<Int.random(in: 0...5) { await Task.yield() }
                                    if i % 3 == 0 { try? await Task.sleep(for: .microseconds(Int.random(in: 1...300))) }
                                    store.finished()
                                    if i % 2 == 0 { try Task.checkCancellation() }           // (half of them don't ask)
                                }
                            }
                        }
                    }
                }
                for _ in 0..<3 {
                    group.addTask {
                        for _ in 0..<Int.random(in: 0...40) { await Task.yield() }
                        await g.drain()
                        #expect(store.open == 0)
                        store.seal()
                    }
                }
            }
            #expect(store.late == 0, "round \(round)")
        }
    }
}

@Suite(.timeLimit(.minutes(1))) struct DataRemovalTests {
    struct No: Error, CustomStringConvertible { var description: String { "no" } }

    @Test func drainsThenRunsItsStepsInOrder() async {
        let g = LifecycleGate(), order = OSAllocatedUnfairLock(initialState: [String]())
        let r = await DataRemoval([
            .init("hooks") { let p = await g.phase; order.withLock { $0.append("hooks \(p)") } },
            .init("cache") { order.withLock { $0.append("cache") }; throw No() },
            .init("folder") { order.withLock { $0.append("folder") } },
        ]).run(gate: g)
        #expect(order.withLock { $0 } == ["hooks drained", "cache", "folder"])
        #expect(r.lines.map(\.outcome) == [.done, .failed("no"), .done] && !r.isComplete)
    }

    @Test func aRequiredStepThatFailsStopsTheRest() async {
        let r = await DataRemoval([.init("hooks", isRequired: true) { throw No() }, .init("folder") { Issue.record("ran") }]).run(gate: LifecycleGate())
        #expect(r.lines.map(\.outcome) == [.failed("no"), .skipped])
    }

    @Test func isFinishedOnceBegun() async {
        let ran = OSAllocatedUnfairLock(initialState: 0)
        let step = DataRemoval.Step("one") { try await Task.sleep(for: .milliseconds(30)); ran.withLock { $0 += 1 } }
        let t = Task { await DataRemoval([step, step]).run(gate: LifecycleGate()) }
        t.cancel()
        #expect(await t.value.isComplete && ran.withLock { $0 } == 2)
    }
}
