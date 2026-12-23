import Foundation
import Testing
@testable import SafeFS
#if canImport(Glibc)
import Glibc
#endif

/// A folder of the test's own, removed with it.
final class Scratch {
    let path: String
    init() throws {
        path = NSTemporaryDirectory() + "safefs-" + UUID().uuidString
        try FileManager.default.createDirectory(atPath: path, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
    }
    deinit { try? FileManager.default.removeItem(atPath: path) }
    var names: [String] { ((try? FileManager.default.contentsOfDirectory(atPath: path)) ?? []).sorted() }
    func text(_ name: String) -> String? { FileManager.default.contents(atPath: path + "/" + name).map { String(decoding: $0, as: UTF8.self) } }
    func put(_ name: String, _ s: String) { FileManager.default.createFile(atPath: path + "/" + name, contents: Data(s.utf8)) }
    func mode(_ name: String) -> mode_t { var st = stat(); return lstat(path + "/" + name, &st) == 0 ? st.st_mode & 0o777 : 0 }
}

func failure(_ f: () throws -> Void) -> FSError? { do { try f(); return nil } catch { return error as? FSError } }

@Suite struct FolderTests {
    @Test func createsOnceAndReplacesWhole() throws {
        let s = try Scratch(), f = try Folder(s.path)
        try f.create("a", Data("one".utf8))
        #expect(s.text("a") == "one" && s.mode("a") == 0o600)
        #expect(failure { try f.create("a", Data("two".utf8)) }?.exists == true && s.text("a") == "one")
        try f.replace("a", Data("three".utf8), mode: 0o644)
        #expect(s.text("a") == "three" && s.mode("a") == 0o644 && s.names == ["a"])
        try f.create("empty", Data())
        #expect(try f.read("empty", max: 0) == Data())
        try f.remove("a"); try f.remove("a")
        #expect(s.names == ["empty"])
    }

    @Test func neverThroughALink() throws {
        let s = try Scratch(), elsewhere = try Scratch(), f = try Folder(s.path)
        elsewhere.put("victim", "safe")
        #expect(symlink(elsewhere.path + "/victim", s.path + "/link") == 0)
        #expect(failure { _ = try f.read("link", max: 100) }?.isLink == true)
        #expect(failure { try f.create("link", Data("x".utf8)) }?.exists == true)
        try f.replace("link", Data("mine".utf8))                                    // the link itself goes, not what it named
        #expect(s.text("link") == "mine" && elsewhere.text("victim") == "safe")
        #expect(symlink(elsewhere.path, s.path + "/dir") == 0)
        #expect(failure { _ = try Folder(s.path + "/dir") }?.isLink == true && failure { _ = try Folder(s.path + "/dir/") }?.isLink == true)
        #expect(try Folder(s.path + "/dir", followingLink: true).read("victim", max: 100) == Data("safe".utf8))
        try f.remove("dir")
        #expect(elsewhere.names == ["victim"])
    }

    @Test func staysInItsFolder() throws {
        let s = try Scratch(), f = try Folder(s.path)
        for bad in ["", ".", "..", "a/b", "../x", "/etc/hosts", "a\0b"] {
            #expect(failure { _ = try f.read(bad, max: 10) }?.step == .name && failure { try f.replace(bad, Data()) }?.step == .name && failure { try f.remove(bad) }?.step == .name)
        }
        // the folder it was opened as, whatever becomes of the path
        #expect(rename(s.path, s.path + "-moved") == 0)
        defer { rename(s.path + "-moved", s.path) }
        try f.create("late", Data("x".utf8))
        #expect(FileManager.default.fileExists(atPath: s.path + "-moved/late") && !FileManager.default.fileExists(atPath: s.path))
    }

    @Test func readsPlainFilesOfABoundedSize() throws {
        let s = try Scratch(), f = try Folder(s.path)
        s.put("ten", "0123456789")
        #expect(try f.read("ten", max: 10).count == 10)
        #expect(failure { _ = try f.read("ten", max: 9) }?.step == .tooLarge)
        #expect(mkfifo(s.path + "/fifo", 0o600) == 0 && failure { _ = try f.read("fifo", max: 9) }?.step == .notRegular)   // (at once)
        #expect(failure { _ = try f.read("none", max: 9) }?.missing == true && failure { _ = try Folder(s.path + "/none") }?.missing == true)
        let large = Data((0..<300_000).map { UInt8(truncatingIfNeeded: $0) })
        try f.create("large", large)
        #expect(try f.read("large", max: 1 << 20) == large)
    }

    /// Of many writers of one name exactly one is first, and no reader ever sees a part of a file.
    @Test func oneWriterWinsAndNothingIsHalfWritten() async throws {
        let s = try Scratch(), f = try Folder(s.path)
        let won = await withTaskGroup(of: Bool.self) { g in
            for i in 0..<16 { g.addTask { (try? f.create("first", Data(repeating: UInt8(i), count: 5000))) != nil } }
            return await g.reduce(0) { $0 + ($1 ? 1 : 0) }
        }
        #expect(won == 1)
        await withTaskGroup(of: Void.self) { g in
            for i in 0..<8 { g.addTask { for _ in 0..<10 { try? f.replace("first", Data(repeating: UInt8(i), count: 5000)) } } }
            for _ in 0..<4 {
                g.addTask {
                    for _ in 0..<50 {
                        let d = try? f.read("first", max: 5000)
                        #expect(d?.count == 5000 && Set(d ?? Data()).count == 1)
                    }
                }
            }
        }
        #expect(s.names == ["first"])
    }

    @Test func sweepsOnlyItsOwnOldLeftovers() throws {
        let s = try Scratch(), f = try Folder(s.path)
        let old = Folder.temporaryName(), young = Folder.temporaryName()
        for n in [old, young, ".other.tmp"] { s.put(n, "x") }
        for n in [old, ".other.tmp"] { try FileManager.default.setAttributes([.modificationDate: Date().addingTimeInterval(-7200)], ofItemAtPath: s.path + "/" + n) }
        f.sweepTemporaries()
        #expect(s.names == [".other.tmp", young].sorted())
    }

    /// The folder it was opened as is swept, not whatever has its path now; and each sweep sees all of it.
    @Test func sweepsTheOpenFolderWhereverItIs() throws {
        let s = try Scratch(), f = try Folder(s.path), moved = s.path + "-moved"
        func leave(_ folder: String) throws -> String {
            let path = folder + "/" + Folder.temporaryName()
            FileManager.default.createFile(atPath: path, contents: Data())
            try FileManager.default.setAttributes([.modificationDate: Date().addingTimeInterval(-7200)], ofItemAtPath: path)
            return path
        }
        #expect(rename(s.path, moved) == 0)
        defer { try? FileManager.default.removeItem(atPath: moved) }
        try FileManager.default.createDirectory(atPath: s.path, withIntermediateDirectories: true)
        let strangers = try leave(s.path)
        for i in 0..<3 {
            let mine = try leave(moved)
            f.sweepTemporaries()
            #expect(!FileManager.default.fileExists(atPath: mine), "sweep \(i)")
        }
        #expect(FileManager.default.fileExists(atPath: strangers))
    }

    #if canImport(Darwin)
    @Test func clonesShareTheirBlocks() throws {
        let s = try Scratch(), f = try Folder(s.path)
        let data = Data((0..<4_000_000).map { UInt8(truncatingIfNeeded: $0 &* 31) })
        try f.create("original", data)
        let before = try #require(DiskSize.measure([s.path]))
        do { try f.clone("copy", from: f, "original") } catch let e as FSError where e.code == ENOTSUP { return }       // not APFS: nothing to see
        #expect(try f.read("copy", max: data.count) == data)
        #expect(failure { try f.clone("copy", from: f, "original") }?.exists == true)
        let after = try #require(DiskSize.measure([s.path]))
        #expect(after.files == 2 && after.logical == 2 * before.logical && after.allocated >= 2 * before.allocated)
        #expect(after.unshared == 0 && before.exclusive >= Int64(data.count) && after.exclusive < Int64(data.count) / 10, "\(before) \(after)")
        #expect(symlink("original", s.path + "/link") == 0 && failure { try f.clone("no", from: f, "link") }?.isLink == true)
    }
    #endif
}

@Suite struct DiskSizeTests {
    @Test func countsEachFileOnce() throws {
        let s = try Scratch(), f = try Folder(s.path)
        try f.create("a", Data(repeating: 1, count: 100_000))
        #expect(link(s.path + "/a", s.path + "/b") == 0 && symlink("/usr", s.path + "/away") == 0)
        try FileManager.default.createDirectory(atPath: s.path + "/sub/deep", withIntermediateDirectories: true)
        s.put("sub/deep/c", String(repeating: "x", count: 5))
        let m = try #require(DiskSize.measure([s.path, s.path + "/a", s.path + "/sub"]))
        // (the link counts as itself, a few bytes long; nothing of /usr)
        #expect(m.files == 3 && m.folders == 3 && m.repeated == 3 && m.unreadable == 0 && m.logical == 100_005 + 4, "\(m)")
        #expect(m.allocated >= 100_000 && m.exclusive <= m.allocated)
    }

    /// A folder swapped for a link, or for another folder, after it was looked at is not read.
    @Test func neverReadsWhatTookAFoldersPlace() throws {
        let s = try Scratch(), elsewhere = try Scratch(), path = s.path + "/folder"
        elsewhere.put("secret", "x")
        try FileManager.default.createDirectory(atPath: path, withIntermediateDirectories: true)
        s.put("folder/a", "x")
        var st = stat()
        #expect(lstat(path, &st) == 0 && DiskSize.names(in: path, being: st) == ["a"])
        #expect(rename(path, s.path + "/away") == 0 && symlink(elsewhere.path, path) == 0)
        #expect(DiskSize.names(in: path, being: st) == nil)
        #expect(unlink(path) == 0 && symlink("away", path) == 0 && DiskSize.names(in: path, being: st) == nil, "not even a link to the folder itself")
        #expect(unlink(path) == 0 && mkdir(path, 0o700) == 0 && DiskSize.names(in: path, being: st) == nil)
    }

    @Test func saysWhatItCouldNotSee() throws {
        let s = try Scratch()
        #expect(DiskSize.measure([s.path + "/none"])?.unreadable == 1)
        #expect(DiskSize.measure([s.path], cancelled: { true }) == nil)
    }
}

@Suite struct TempFolderTests {
    @Test func isTheUsersOwnWhateverTheEnvironment() throws {
        let p = try TempFolder.path()
        #expect(p.hasPrefix("/") && !p.hasSuffix("/") && TempFolder.isOwn(p, closed: false))
        #if canImport(Darwin)
        let was = getenv("TMPDIR").map { String(cString: $0) }
        setenv("TMPDIR", "/somewhere/else/", 1)
        defer { if let was { setenv("TMPDIR", was, 1) } else { unsetenv("TMPDIR") } }
        #expect(try TempFolder.path() == p)
        #endif
        #expect(TempFolder.unslashed("/a//") == "/a" && TempFolder.unslashed("/") == "/")
    }
}
