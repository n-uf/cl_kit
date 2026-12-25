import Foundation
import Testing
@testable import SafeFS
#if canImport(Glibc)
import Glibc
#elseif canImport(Musl)
import Musl
#endif

@Suite struct PeerFoldersTests {
    /// Makes each folder of `below` that isn't there, with exactly `mode` whatever the umask is (Foundation gives the ones on the
    /// way the umask's).
    private func folders(_ root: Scratch, _ below: String, mode: mode_t = 0o700) throws {
        var path = root.path
        for part in below.split(separator: "/") {
            path += "/" + part
            if mkdir(path, mode) == 0 { try #require(chmod(path, mode) == 0) } else { try #require(errno == EEXIST) }
        }
    }

    /// A peer's store; its root `n-uf/<slug>`, as `discover` returns it.
    private func makeStore(_ root: Scratch, slug: String) throws -> URL {
        try folders(root, "n-uf/" + slug + "/readings/v2")
        return URL(fileURLWithPath: PeerFolders.canonicalPath(root.path + "/n-uf/" + slug), isDirectory: true)
    }

    private func url(_ root: Scratch, _ below: String = "") -> URL { URL(fileURLWithPath: root.path + below, isDirectory: true) }

    /// Where a level's folder of the store `slug` is, below the scratch folder.
    private func place(_ level: PeerFolders.Level, slug: String) -> String {
        switch level {
        case .nuf: "/n-uf"
        case .slug: "/n-uf/" + slug
        case .readings: "/n-uf/" + slug + "/readings"
        case .v2: "/n-uf/" + slug + "/readings/v2"
        }
    }

    @Test func validatesSlugGrammar() {
        for good in ["a", "0", "app-1", "my_app.v2", "a.b-c_0", String(repeating: "a", count: 64)] {
            #expect(PeerFolders.isValidSlug(good), "\(good)")
        }
        for bad in [
            "", ".", "..", ".hidden", ".ds_store", "-leading", "_leading", "Upper", "mixedCase",
            "a/b", "../escape", "a b", "a\0b", "a:b", "äpp", String(repeating: "a", count: 65),
        ] {
            #expect(!PeerFolders.isValidSlug(bad), "\(bad)")
        }
    }

    /// agent-usage adds `readings/v2` to the root it is given: the root is what is returned, not the folder that was looked for.
    @Test func returnsStoreRootsNotReadingsFolders() throws {
        let root = try Scratch()
        _ = try makeStore(root, slug: "alpha")
        let found = PeerFolders.discover(under: url(root))
        #expect(found.map(\.path) == [PeerFolders.canonicalPath(root.path) + "/n-uf/alpha"])
        #expect(found.allSatisfy { FileManager.default.fileExists(atPath: $0.path + "/readings/v2") })
    }

    @Test func discoversSortedPeersAndExcludesOwnSlug() throws {
        let root = try Scratch()
        let zeta = try makeStore(root, slug: "zeta")
        let alpha = try makeStore(root, slug: "alpha.1")
        let own = try makeStore(root, slug: "my-app")
        let mid = try makeStore(root, slug: "mid_2")
        // Non-store directories and invalid slugs are ignored.
        for other in [".hidden/readings/v2", "BadCase/readings/v2", "no-readings", "no-v2/readings"] { try folders(root, "n-uf/" + other) }

        #expect(PeerFolders.discover(under: url(root)) == [alpha, mid, own, zeta])
        #expect(PeerFolders.discover(under: url(root), ownSlug: "my-app") == [alpha, mid, zeta])
        // excludingStore, the caller's own store root, excludes it without ownSlug, also through a link and as a legacy store.
        #expect(PeerFolders.discover(under: url(root), excludingStore: own) == [alpha, mid, zeta])
        #expect(symlink(own.path, root.path + "/own-alias") == 0)
        #expect(PeerFolders.discover(under: url(root), legacyStores: [own], excludingStore: url(root, "/own-alias")) == [alpha, mid, zeta])
    }

    @Test func rejectsSymlinksAndNonDirectoriesAtEveryLevel() throws {
        let root = try Scratch(), external = try Scratch()
        for real in ["real/readings/v2", "readings/v2", "v2"] { try folders(external, real) }

        // 1. Symlinked `n-uf` directory is rejected completely.
        let nufLinkRoot = try Scratch()
        #expect(symlink(external.path, nufLinkRoot.path + "/n-uf") == 0)
        #expect(PeerFolders.discover(under: url(nufLinkRoot)).isEmpty)

        // 2. Valid `n-uf` containing symlinked `<app-slug>`, `readings`, and `v2`, plus regular files.
        let valid = try makeStore(root, slug: "good")
        #expect(symlink(external.path + "/real", root.path + "/n-uf/sym-slug") == 0)
        try folders(root, "n-uf/sym-readings")
        #expect(symlink(external.path + "/readings", root.path + "/n-uf/sym-readings/readings") == 0)
        try folders(root, "n-uf/sym-v2/readings")
        #expect(symlink(external.path + "/v2", root.path + "/n-uf/sym-v2/readings/v2") == 0)

        root.put("n-uf/file-slug", "not a dir")
        try folders(root, "n-uf/file-readings")
        root.put("n-uf/file-readings/readings", "not a dir")
        try folders(root, "n-uf/file-v2/readings")
        root.put("n-uf/file-v2/readings/v2", "not a dir")

        #expect(PeerFolders.discover(under: url(root)) == [valid])
    }

    /// A FIFO is refused at once: opening one to read would wait for a writer.
    @Test func rejectsFIFOsAtEveryLevel() throws {
        let nufRoot = try Scratch()
        #expect(mkfifo(nufRoot.path + "/n-uf", 0o600) == 0)
        #expect(PeerFolders.discover(under: url(nufRoot)).isEmpty)

        let root = try Scratch()
        let valid = try makeStore(root, slug: "good")
        #expect(mkfifo(root.path + "/n-uf/fifo-slug", 0o600) == 0)
        try folders(root, "n-uf/fifo-readings")
        #expect(mkfifo(root.path + "/n-uf/fifo-readings/readings", 0o600) == 0)
        try folders(root, "n-uf/fifo-v2/readings")
        #expect(mkfifo(root.path + "/n-uf/fifo-v2/readings/v2", 0o600) == 0)
        #expect(PeerFolders.discover(under: url(root)) == [valid])
    }

    /// Each level's owner is looked at on its own: one that is another user's is enough, whoever owns the other three.
    @Test(arguments: PeerFolders.Level.allCases) func rejectsAnotherUsersDirectory(at level: PeerFolders.Level) throws {
        let root = try Scratch(), user = geteuid(), other = user &+ 1
        let valid = try makeStore(root, slug: "alpha")
        #expect(PeerFolders.discover(under: url(root), expectedUID: { _ in user }) == [valid])
        #expect(PeerFolders.discover(under: url(root), expectedUID: { $0 == level ? other : user }).isEmpty)
    }

    /// The same rule as agent-usage's `own_folder`: what the group or others can write to isn't this user's alone.
    @Test(arguments: PeerFolders.Level.allCases) func rejectsDirectoriesOthersCanWriteTo(at level: PeerFolders.Level) throws {
        let root = try Scratch()
        let valid = try makeStore(root, slug: "alpha")
        let path = root.path + place(level, slug: "alpha")
        for mode: mode_t in [0o777, 0o775, 0o757, 0o720, 0o702] {
            #expect(chmod(path, mode) == 0)
            #expect(PeerFolders.discover(under: url(root)).isEmpty, "\(String(mode, radix: 8))")
        }
        for mode: mode_t in [0o755, 0o700] {
            #expect(chmod(path, mode) == 0)
            #expect(PeerFolders.discover(under: url(root)) == [valid], "\(String(mode, radix: 8))")
        }
    }

    /// The path is resolved after the folders were checked by descriptor. One put in the place of a checked one meanwhile, a link or
    /// a folder, is not returned in its stead.
    @Test(arguments: [PeerFolders.Level.nuf, .slug], [true, false]) func returnsOnlyTheDirectoryItValidated(swapped: PeerFolders.Level, byLink: Bool) throws {
        let root = try Scratch(), external = try Scratch(), user = geteuid()
        _ = try makeStore(root, slug: "alpha")
        for real in ["alpha/readings/v2", "readings/v2"] { try folders(external, real) }
        let path = root.path + place(swapped, slug: "alpha")
        var done = false
        let found = PeerFolders.discover(under: url(root), expectedUID: { level in
            // `n-uf` and `<slug>` are open by now, and `readings` is checked
            if level == .v2, !done {
                done = rename(path, root.path + "/moved") == 0
                    && (byLink ? symlink(external.path + (swapped == .slug ? "/alpha" : ""), path) == 0 : rename(external.path + (swapped == .slug ? "/alpha" : ""), path) == 0)
            }
            return user
        })
        #expect(done && found.isEmpty)
    }

    @Test func capsDiscoveredSlugsAtMax16Deterministically() throws {
        let root = try Scratch()
        var all: [URL] = []
        // Create 22 valid peers out of order, plus invalid / non-v2 entries that must not consume cap slots.
        try folders(root, "n-uf/00-no-readings")
        try folders(root, "n-uf/.00-hidden/readings/v2")
        _ = try makeStore(root, slug: "00-own")
        for i in (1...22).reversed() {
            let slug = String(format: "peer-%02d", i)
            all.append(try makeStore(root, slug: slug))
        }
        all.sort { $0.path.utf8.lexicographicallyPrecedes($1.path.utf8) }

        let legacy = url(root, "/legacy-store")
        let found = PeerFolders.discover(under: url(root), ownSlug: "00-own", legacyStores: [legacy])
        #expect(found.count == PeerFolders.maxDiscovered + 1)
        #expect(Array(found.prefix(16)) == Array(all.prefix(16)))
        #expect(found.last == legacy)
    }

    @Test func deduplicatesCanonicalRealpathsAgainstLegacyStores() throws {
        let root = try Scratch()
        let alpha = try makeStore(root, slug: "alpha")
        let beta = try makeStore(root, slug: "beta")

        // A symlink alias in another folder pointing to alpha's real store root.
        #expect(symlink(alpha.path, root.path + "/legacy-alias") == 0)
        try folders(root, "legacy-real")
        let existing = url(root, "/legacy-real"), missing = url(root, "/legacy-missing/store")

        let found = PeerFolders.discover(
            under: url(root),
            legacyStores: [
                url(root, "/legacy-alias"),
                url(root, "/n-uf/beta/"),
                beta,
                existing,
                url(root, "/legacy-real/"),
                missing,
                url(root, "/./legacy-missing/store/"),
            ]
        )
        #expect(found == [alpha, beta, existing, missing])
    }

    @Test func ignoresMissingOrUnreadableNufDirectoryCleanly() throws {
        let root = try Scratch()
        let legacy = url(root, "/legacy")

        // Missing applicationSupport root, then one without `n-uf/`
        #expect(PeerFolders.discover(under: url(root, "/does-not-exist"), legacyStores: [legacy]) == [legacy])
        #expect(PeerFolders.discover(under: url(root), legacyStores: [legacy]) == [legacy])

        // Unreadable `n-uf/` directory (mode 000) when not running as root
        if geteuid() != 0 {
            let nuf = root.path + "/n-uf"
            _ = try makeStore(root, slug: "hidden-by-perms")
            #expect(chmod(nuf, 0o000) == 0)
            defer { _ = chmod(nuf, 0o700) }
            #expect(PeerFolders.discover(under: url(root), legacyStores: [legacy]) == [legacy])
        }
    }
}
