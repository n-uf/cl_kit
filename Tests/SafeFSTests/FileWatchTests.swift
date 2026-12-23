#if canImport(Darwin)
import Foundation
import Testing
import os
@testable import SafeFS

/// Counts what it is told, and can be waited on.
final class Bell: Sendable {
    private let rung = OSAllocatedUnfairLock(initialState: 0)
    func ring() { rung.withLock { $0 += 1 } }
    var count: Int { rung.withLock { $0 } }
    /// More than `n` within `s` seconds.
    func passes(_ n: Int, within s: Double = 5) async -> Bool {
        let end = ContinuousClock.now + .seconds(s)
        while ContinuousClock.now < end { if count > n { return true }; try? await Task.sleep(for: .milliseconds(5)) }
        return count > n
    }
}

@Suite struct FileWatchTests {
    /// Every way a watched path changes is told, with the sweep far away: so it is the kernel's word.
    @Test func hearsEveryChange() async throws {
        let s = try Scratch(), f = try Folder(s.path), bell = Bell()
        let file = s.path + "/log", late = s.path + "/later/deep/file"
        s.put("log", "1")
        let w = FileWatch([file, late], queue: DispatchQueue(label: "watch"), sweep: 3600) { bell.ring() }
        func told(_ what: String, _ change: () throws -> Void) async throws {
            try? await Task.sleep(for: .milliseconds(100))                         // the last one settled
            let n = bell.count
            try change()
            #expect(await bell.passes(n), "\(what)")
        }
        try await told("a line appended") { let h = FileHandle(forWritingAtPath: file)!; h.seekToEndOfFile(); h.write(Data("2".utf8)); try h.close() }
        try await told("replaced by a rename") { try f.replace("log", Data("3".utf8)) }
        try await told("written after it was replaced") { try Data("4".utf8).write(to: URL(fileURLWithPath: file)) }
        try await told("removed") { try f.remove("log") }
        try await told("made again") { s.put("log", "5") }
        try await told("a folder above a path that isn't there") { try FileManager.default.createDirectory(atPath: s.path + "/later/deep", withIntermediateDirectories: true) }
        try await told("then the file itself") { FileManager.default.createFile(atPath: late, contents: Data()) }
        w.stop()
        try? await Task.sleep(for: .milliseconds(100))
        let n = bell.count
        s.put("log", "6")
        #expect(await !bell.passes(n, within: 0.3), "stopped: nothing more is told")
    }

    @Test func sweepsWhateverTheKernelSays() async throws {
        let s = try Scratch(), bell = Bell()
        let w = FileWatch([s.path], queue: DispatchQueue(label: "watch"), sweep: 0.05) { bell.ring() }
        #expect(await bell.passes(2))
        w.stop()
    }

    @Test func manyEventsAreOneWord() async throws {
        let s = try Scratch(), bell = Bell()
        let w = FileWatch([s.path], queue: DispatchQueue(label: "watch"), sweep: 3600, settle: 0.3) { bell.ring() }
        let begun = ContinuousClock.now
        for i in 0..<50 { s.put("f\(i)", "x") }
        let took = ContinuousClock.now - begun
        #expect(await bell.passes(0))
        try? await Task.sleep(for: .milliseconds(700))
        // (one word for each `settle` the writing took, however slow the machine, and one more)
        #expect(bell.count <= Int(took / .seconds(0.3)) + 2, "\(bell.count) in \(took)")
        w.stop()
    }
}
#endif
