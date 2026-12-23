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

    /// How many of this process's descriptors are open on the file or folder `st` is of.
    private func held(_ st: stat) -> Int {
        (0..<getdtablesize()).filter { fd in var s = stat(); return fstat(fd, &s) == 0 && s.st_dev == st.st_dev && s.st_ino == st.st_ino }.count
    }
    private func look(_ path: String) -> stat { var st = stat(); #expect(lstat(path, &st) == 0, "\(path)"); return st }
    private func until(_ done: () -> Bool) async -> Bool {
        let end = ContinuousClock.now + .seconds(5)
        while !done(), ContinuousClock.now < end { try? await Task.sleep(for: .milliseconds(5)) }
        return done()
    }

    /// A link with the path's own name is watched itself: another put in its place is told; what it points at is never opened.
    @Test func watchesALinkAndNeverThroughIt() async throws {
        let s = try Scratch(), bell = Bell(), link = s.path + "/link"
        s.put("one", "1"); s.put("two", "2")
        #expect(symlink("one", link) == 0 && symlink("two", s.path + "/next") == 0)
        let w = FileWatch([link], queue: DispatchQueue(label: "watch"), sweep: 3600) { bell.ring() }
        #expect(held(look(link)) == 1 && held(look(s.path + "/one")) == 0)
        try Data("changed".utf8).write(to: URL(fileURLWithPath: s.path + "/one"))
        #expect(await !bell.passes(0, within: 0.3), "what the link points at isn't the link")
        let first = look(link)
        #expect(rename(s.path + "/next", link) == 0)
        #expect(await bell.passes(0), "another link in its place")
        // (the old link's descriptor is closed by the source's cancel handler, a moment after the bell)
        #expect(await until { held(first) == 0 }, "the link that is gone is let go")
        #expect(held(look(link)) == 1 && held(look(s.path + "/two")) == 0)
        try? await Task.sleep(for: .milliseconds(100))
        let n = bell.count
        #expect(unlink(link) == 0)
        #expect(await bell.passes(n), "the link removed")
        // a slash at the end changes nothing of this
        #expect(symlink(".", link) == 0)
        let slashed = FileWatch([link + "/"], queue: DispatchQueue(label: "watch"), sweep: 3600) {}
        #expect(held(look(link)) >= 1)
        slashed.stop(); w.stop()
        let last = look(link)
        #expect(await until { held(last) == 0 }, "stopped: nothing stays open")
    }

    /// A link to a folder on the way to a path that isn't there is looked through, as /tmp is.
    @Test func looksThroughALinkOnTheWay() async throws {
        let s = try Scratch(), bell = Bell()
        try FileManager.default.createDirectory(atPath: s.path + "/real", withIntermediateDirectories: true)
        #expect(symlink("real", s.path + "/alias") == 0)
        let w = FileWatch([s.path + "/alias/late"], queue: DispatchQueue(label: "watch"), sweep: 3600) { bell.ring() }
        #expect(held(look(s.path + "/real")) == 1)
        s.put("real/late", "x")
        #expect(await bell.passes(0))
        w.stop()
    }

    /// A path that leaves nothing to watch (a file now stands where its folder was) lets go of what was watched for it; and it is
    /// watched again once there is something.
    @Test func nothingStaysOpenForAPathThatVanished() async throws {
        let s = try Scratch(), bell = Bell(), folder = s.path + "/folder"
        try FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true)
        s.put("folder/log", "1"); s.put("other", "x")
        let file = look(folder + "/log"), was = look(folder)
        let w = FileWatch([folder + "/log", folder + "/late"], queue: DispatchQueue(label: "watch"), sweep: 0.2) { bell.ring() }
        #expect(held(file) == 1 && held(was) == 1)
        #expect(rename(folder, s.path + "/moved") == 0 && rename(s.path + "/other", folder) == 0)
        #expect(await until { held(file) == 0 && held(was) == 0 }, "\(held(file)) and \(held(was)) still open")
        #expect(unlink(folder) == 0 && rename(s.path + "/moved", folder) == 0)
        #expect(await until { held(file) == 1 && held(was) == 1 }, "there again: watched again")
        w.stop()
        #expect(await until { held(file) == 0 && held(was) == 0 })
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
