import Darwin
import Foundation
import Testing
@testable import SafeNet

/// A caches folder of the test's own, and a place outside it, removed with it.
private final class Scratch {
    let root: URL
    var caches: URL { root.appendingPathComponent("Caches") }
    var outside: URL { root.appendingPathComponent("outside") }

    init() throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("safenet-" + UUID().uuidString)
        for d in [caches, outside] { try FileManager.default.createDirectory(at: d, withIntermediateDirectories: true) }
    }
    deinit { try? FileManager.default.removeItem(at: root) }

    func folder(_ u: URL) throws { try FileManager.default.createDirectory(at: u, withIntermediateDirectories: true) }
    func put(_ u: URL) throws { try Data("x".utf8).write(to: u) }
    func link(_ u: URL, to: URL) throws { try FileManager.default.createSymbolicLink(at: u, withDestinationURL: to) }
    func there(_ u: URL) -> Bool { var st = stat(); return lstat(u.path, &st) == 0 }
    /// Every name below the root, links not followed.
    var all: Set<String> { Set(FileManager.default.enumerator(atPath: root.path)!.compactMap { $0 as? String }) }
}

@Suite struct CacheTests {
    static let database = ["Cache.db", "Cache.db-journal", "Cache.db-wal", "Cache.db-shm"]
    static let id = "com.example.app"

    @Test func theSharedCacheKeepsNothing() throws {
        let s = try Scratch(), folder = s.caches.appendingPathComponent(Self.id)
        try s.folder(folder)
        try s.put(folder.appendingPathComponent("Cache.db"))
        SafeNet.hardenProcessCaches(in: s.caches)
        #expect(URLCache.shared.memoryCapacity == 0 && URLCache.shared.diskCapacity == 0)
        #expect(s.there(folder.appendingPathComponent("Cache.db")), "no bundle id: nothing removed")
        #expect(SafeNet.hardenProcessCaches(bundleIDs: [Self.id], in: s.caches).isEmpty)
        #expect(!s.there(folder.appendingPathComponent("Cache.db")))

        let request = URLRequest(url: URL(string: "https://api.example.com/kept")!)
        let reply = HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: "HTTP/1.1", headerFields: ["Cache-Control": "max-age=3600"])!
        URLCache.shared.storeCachedResponse(CachedURLResponse(response: reply, data: Data("x".utf8)), for: request)
        #expect(URLCache.shared.cachedResponse(for: request) == nil)
    }

    /// Any mix of files, folders and links under any names: only the four names go, only where they are plain files, only in the plain
    /// folders of the ids that were given.
    @Test func removesOnlyTheDatabase() throws {
        var g = Seeded(6)
        let names = Self.database + ["Cache.db-old", "cache", "Cache.db.bak", "fsCachedData", "notes.txt"]
        for round in 0..<60 {
            let s = try Scratch(), ids = ["com.example.app", "com.example.agent", "com.example.other"], given = ids.filter { _ in Bool.random(using: &g) }
            var goes: Set<String> = []
            for id in ids {
                let linked = Int.random(in: 0..<4, using: &g) == 0, real = linked ? s.outside.appendingPathComponent(id) : s.caches.appendingPathComponent(id)
                try s.folder(real)
                if linked { try s.link(s.caches.appendingPathComponent(id), to: real) }
                for name in names where Int.random(in: 0..<4, using: &g) > 0 {
                    let at = real.appendingPathComponent(name)
                    switch Int.random(in: 0..<5, using: &g) {
                    case 0:
                        let target = s.outside.appendingPathComponent("\(id)-\(name)")
                        try s.put(target)
                        try s.link(at, to: target)
                    case 1: try s.folder(at)
                    default:
                        try s.put(at)
                        if !linked, given.contains(id), Self.database.contains(name) { goes.insert("Caches/\(id)/\(name)") }
                    }
                }
            }
            let before = s.all
            #expect(SafeNet.purgeLegacyURLCaches(in: s.caches, bundleIDs: given).isEmpty)
            #expect(before.subtracting(s.all) == goes && s.all.isSubset(of: before), "round \(round)")
        }
    }

    /// An id is one folder's name: none leads to another folder.
    @Test func anIDIsOneName() throws {
        let s = try Scratch()
        try s.folder(s.caches.appendingPathComponent("a/b"))
        for u in [s.root, s.caches, s.outside, s.caches.appendingPathComponent("a/b")] { try s.put(u.appendingPathComponent("Cache.db")) }
        let before = s.all
        SafeNet.purgeLegacyURLCaches(in: s.caches, bundleIDs: ["", ".", "..", "../outside", "a/b", "/", s.outside.path, "a/../../outside", "..\0"])
        #expect(s.all == before)
    }

    /// Nor does a slash with a combining mark after it, which isn't the Character "/" but is the system's slash.
    @Test func aSlashWithAMarkIsASlash() throws {
        let s = try Scratch(), ids = ["/\u{0301}", "a/\u{0301}b"]
        for folder in ["\u{0301}", "a/\u{0301}b"].map(s.caches.appendingPathComponent) {
            try s.folder(folder)
            try s.put(folder.appendingPathComponent("Cache.db"))
        }
        let before = s.all
        for id in ids {
            #expect(s.there(s.caches.appendingPathComponent(id).appendingPathComponent("Cache.db")), "the id does lead to a file")
            #expect(SafeNet.purgeLegacyURLCaches(in: s.caches, bundleIDs: [id]).isEmpty)
        }
        #expect(s.all == before)
    }

    @Test func nothingThereAndWhatIsLeft() throws {
        let s = try Scratch(), folder = s.caches.appendingPathComponent(Self.id), before = s.all
        #expect(SafeNet.purgeLegacyURLCaches(in: s.caches, bundleIDs: [Self.id]).isEmpty && SafeNet.purgeLegacyURLCaches(in: nil, bundleIDs: [Self.id]).isEmpty)
        #expect(SafeNet.purgeLegacyURLCaches(in: s.root.appendingPathComponent("none"), bundleIDs: [Self.id]).isEmpty && s.all == before)

        // a folder nothing can be removed from: the file is told of
        try s.folder(folder)
        try s.put(folder.appendingPathComponent("Cache.db"))
        try FileManager.default.setAttributes([.posixPermissions: 0o500], ofItemAtPath: folder.path)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: folder.path) }
        #expect(SafeNet.purgeLegacyURLCaches(in: s.caches, bundleIDs: [Self.id]).map(\.lastPathComponent) == ["Cache.db"])
    }
}
