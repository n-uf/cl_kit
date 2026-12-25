import Foundation
import Testing
@testable import SafeFS
#if canImport(Glibc)
import Glibc
#elseif canImport(Musl)
import Musl
#endif

@Suite struct PeerFoldersTests {
    private func makeStore(_ root: Scratch, slug: String) throws -> URL {
        let dir = root.path + "/n-uf/" + slug + "/readings/v2"
        try FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        return URL(fileURLWithPath: PeerFolders.canonicalPath(dir), isDirectory: true)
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

    @Test func discoversSortedPeersAndExcludesOwnSlug() throws {
        let root = try Scratch()
        let zeta = try makeStore(root, slug: "zeta")
        let alpha = try makeStore(root, slug: "alpha.1")
        let own = try makeStore(root, slug: "my-app")
        let mid = try makeStore(root, slug: "mid_2")
        // Non-store directories and invalid slugs are ignored.
        try FileManager.default.createDirectory(atPath: root.path + "/n-uf/.hidden/readings/v2", withIntermediateDirectories: true)
        try FileManager.default.createDirectory(atPath: root.path + "/n-uf/BadCase/readings/v2", withIntermediateDirectories: true)
        try FileManager.default.createDirectory(atPath: root.path + "/n-uf/no-readings", withIntermediateDirectories: true)
        try FileManager.default.createDirectory(atPath: root.path + "/n-uf/no-v2/readings", withIntermediateDirectories: true)

        let appSupport = URL(fileURLWithPath: root.path, isDirectory: true)
        let found = PeerFolders.discover(under: appSupport, ownSlug: "my-app")
        #expect(found == [alpha, mid, zeta])
        #expect(!found.contains(own))

        // excludingStore also excludes own store even when ownSlug is omitted.
        let foundByStore = PeerFolders.discover(under: appSupport, excludingStore: own)
        #expect(foundByStore == [alpha, mid, zeta])
    }

    @Test func rejectsSymlinksAndNonDirectoriesAtEveryLevel() throws {
        let root = try Scratch(), external = try Scratch()
        try FileManager.default.createDirectory(atPath: external.path + "/real/readings/v2", withIntermediateDirectories: true)
        try FileManager.default.createDirectory(atPath: external.path + "/readings/v2", withIntermediateDirectories: true)
        try FileManager.default.createDirectory(atPath: external.path + "/v2", withIntermediateDirectories: true)

        let appSupport = URL(fileURLWithPath: root.path, isDirectory: true)

        // 1. Symlinked `n-uf` directory is rejected completely.
        let nufLinkRoot = try Scratch()
        #expect(symlink(external.path, nufLinkRoot.path + "/n-uf") == 0)
        #expect(PeerFolders.discover(under: URL(fileURLWithPath: nufLinkRoot.path, isDirectory: true)).isEmpty)

        // 2. Valid `n-uf` containing symlinked `<app-slug>`, `readings`, and `v2`, plus regular files.
        let valid = try makeStore(root, slug: "good")
        #expect(symlink(external.path + "/real", root.path + "/n-uf/sym-slug") == 0)

        try FileManager.default.createDirectory(atPath: root.path + "/n-uf/sym-readings", withIntermediateDirectories: true)
        #expect(symlink(external.path + "/readings", root.path + "/n-uf/sym-readings/readings") == 0)

        try FileManager.default.createDirectory(atPath: root.path + "/n-uf/sym-v2/readings", withIntermediateDirectories: true)
        #expect(symlink(external.path + "/v2", root.path + "/n-uf/sym-v2/readings/v2") == 0)

        root.put("n-uf/file-slug", "not a dir")
        try FileManager.default.createDirectory(atPath: root.path + "/n-uf/file-readings", withIntermediateDirectories: true)
        root.put("n-uf/file-readings/readings", "not a dir")
        try FileManager.default.createDirectory(atPath: root.path + "/n-uf/file-v2/readings", withIntermediateDirectories: true)
        root.put("n-uf/file-v2/readings/v2", "not a dir")

        let found = PeerFolders.discover(under: appSupport)
        #expect(found == [valid])
    }

    @Test func enforcesUIDOwnership() throws {
        let root = try Scratch()
        let valid = try makeStore(root, slug: "alpha")
        let appSupport = URL(fileURLWithPath: root.path, isDirectory: true)
        let myUID = geteuid()
        let otherUID: uid_t = myUID == 0 ? 1 : 0

        #expect(PeerFolders.discover(under: appSupport, expectedUID: myUID) == [valid])
        #expect(PeerFolders.discover(under: appSupport, expectedUID: otherUID).isEmpty)

        // Real non-user-owned directory check when running as a non-root user.
        if myUID != 0 {
            let systemRoot = URL(fileURLWithPath: "/", isDirectory: true)
            #expect(PeerFolders.discover(under: systemRoot).isEmpty)
        }
    }

    @Test func capsDiscoveredSlugsAtMax16Deterministically() throws {
        let root = try Scratch()
        var all: [URL] = []
        // Create 22 valid peers out of order, plus invalid / non-v2 entries that must not consume cap slots.
        try FileManager.default.createDirectory(atPath: root.path + "/n-uf/00-no-readings", withIntermediateDirectories: true)
        try FileManager.default.createDirectory(atPath: root.path + "/n-uf/.00-hidden/readings/v2", withIntermediateDirectories: true)
        _ = try makeStore(root, slug: "00-own")
        for i in (1...22).reversed() {
            let slug = String(format: "peer-%02d", i)
            all.append(try makeStore(root, slug: slug))
        }
        all.sort { $0.path.utf8.lexicographicallyPrecedes($1.path.utf8) }

        let legacy = URL(fileURLWithPath: root.path + "/legacy-store", isDirectory: true)
        let found = PeerFolders.discover(
            under: URL(fileURLWithPath: root.path, isDirectory: true),
            ownSlug: "00-own",
            legacyStores: [legacy]
        )
        #expect(found.count == PeerFolders.maxDiscovered + 1)
        #expect(Array(found.prefix(16)) == Array(all.prefix(16)))
        #expect(found.last == legacy)
    }

    @Test func deduplicatesCanonicalRealpathsAgainstLegacyStores() throws {
        let root = try Scratch()
        let alpha = try makeStore(root, slug: "alpha")
        let beta = try makeStore(root, slug: "beta")

        // Create a symlink alias in another folder pointing to alpha's real v2 store.
        let aliasPath = root.path + "/legacy-alias"
        #expect(symlink(alpha.path, aliasPath) == 0)

        let existingLegacyPath = root.path + "/legacy-real"
        try FileManager.default.createDirectory(atPath: existingLegacyPath, withIntermediateDirectories: true)
        let missingLegacyA = URL(fileURLWithPath: root.path + "/legacy-missing/v2", isDirectory: true)
        let missingLegacyADup = URL(fileURLWithPath: root.path + "/./legacy-missing/v2/", isDirectory: true)

        let found = PeerFolders.discover(
            under: URL(fileURLWithPath: root.path, isDirectory: true),
            legacyStores: [
                URL(fileURLWithPath: aliasPath, isDirectory: true),
                URL(fileURLWithPath: root.path + "/n-uf/beta/readings/v2/", isDirectory: true),
                URL(fileURLWithPath: existingLegacyPath, isDirectory: true),
                URL(fileURLWithPath: existingLegacyPath + "/", isDirectory: true),
                missingLegacyA,
                missingLegacyADup,
            ]
        )

        #expect(found.count == 4)
        #expect(found[0] == alpha)
        #expect(found[1] == beta)
        #expect(PeerFolders.canonicalPath(found[2].path) == PeerFolders.canonicalPath(existingLegacyPath))
        #expect(PeerFolders.canonicalPath(found[3].path) == PeerFolders.canonicalPath(missingLegacyA.path))
    }

    @Test func ignoresMissingOrUnreadableNufDirectoryCleanly() throws {
        let root = try Scratch()
        let legacy = URL(fileURLWithPath: root.path + "/legacy", isDirectory: true)

        // Missing applicationSupport root
        let missingRoot = URL(fileURLWithPath: root.path + "/does-not-exist", isDirectory: true)
        #expect(PeerFolders.discover(under: missingRoot, legacyStores: [legacy]) == [legacy])

        // Existing applicationSupport without `n-uf/`
        let appSupport = URL(fileURLWithPath: root.path, isDirectory: true)
        #expect(PeerFolders.discover(under: appSupport, legacyStores: [legacy]) == [legacy])

        // Unreadable `n-uf/` directory (mode 000) when not running as root
        if geteuid() != 0 {
            let nuf = root.path + "/n-uf"
            _ = try makeStore(root, slug: "hidden-by-perms")
            #expect(chmod(nuf, 0o000) == 0)
            defer { _ = chmod(nuf, 0o700) }
            #expect(PeerFolders.discover(under: appSupport, legacyStores: [legacy]) == [legacy])
        }
    }
}
