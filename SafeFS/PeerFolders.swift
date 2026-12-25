// SafeFS · peer-store folder discovery: scans `<root>/n-uf/<slug>/readings/v2/` without following symbolic links, accepting only
// directories owned by the effective user and valid lowercase slugs, capped and sorted deterministically, deduplicated by
// canonical realpath against any explicit legacy stores.
//
// Foundation and the C library only: builds for app extensions and for Linux.

import Foundation
#if canImport(Glibc)
import Glibc
#elseif canImport(Musl)
import Musl
#endif

public enum PeerFolders {
    /// Default cap on peer slugs discovered under `<root>/n-uf/`.
    public static let maxDiscovered = 16

    /// Validates `<app-slug>` against `^[a-z0-9][a-z0-9._-]{0,63}$` (no hidden dots, no slashes, no traversal).
    public static func isValidSlug(_ slug: String) -> Bool {
        let utf8 = slug.utf8
        guard (1...64).contains(utf8.count), let first = utf8.first, isAlnum(first) else { return false }
        return utf8.dropFirst().allSatisfy { isAlnum($0) || $0 == 0x2E || $0 == 0x5F || $0 == 0x2D }
    }

    /// Scans `<applicationSupport>/n-uf/<app-slug>/readings/v2/` alongside any explicit `legacyStores`.
    /// Missing or unreadable `n-uf/` directories are ignored without throwing; symlinked or wrong-UID directories at any level
    /// (`n-uf`, `<app-slug>`, `readings`, `v2`) are rejected.
    public static func discover(
        under applicationSupport: URL,
        ownSlug: String? = nil,
        legacyStores: [URL] = [],
        excludingStore: URL? = nil,
        maxDiscovered: Int = PeerFolders.maxDiscovered
    ) -> [URL] {
        discover(
            under: applicationSupport,
            ownSlug: ownSlug,
            legacyStores: legacyStores,
            excludingStore: excludingStore,
            maxDiscovered: maxDiscovered,
            expectedUID: geteuid()
        )
    }

    internal static func discover(
        under applicationSupport: URL,
        ownSlug: String? = nil,
        legacyStores: [URL] = [],
        excludingStore: URL? = nil,
        maxDiscovered: Int = PeerFolders.maxDiscovered,
        expectedUID: uid_t
    ) -> [URL] {
        var result: [URL] = []
        var seen = Set<String>()
        if let excludingStore {
            seen.insert(canonicalPath(excludingStore.path))
        }

        if maxDiscovered > 0 {
            let rootPath = TempFolder.unslashed(applicationSupport.path)
            let rootFD = retrying { open(rootPath, O_RDONLY | O_DIRECTORY | O_CLOEXEC) }
            if rootFD >= 0 {
                defer { close(rootFD) }
                if let nufFD = openOwnedDirectory(in: rootFD, name: "n-uf", expectedUID: expectedUID) {
                    defer { close(nufFD) }
                    let listFD = retrying { openat(nufFD, ".", O_RDONLY | O_DIRECTORY | O_CLOEXEC) }
                    if listFD >= 0, let entries = DiskSize.names(ofOpen: listFD) {
                        let slugs = entries
                            .filter { isValidSlug($0) && $0 != ownSlug }
                            .sorted { $0.utf8.lexicographicallyPrecedes($1.utf8) }
                        let nufURL = URL(fileURLWithPath: rootPath, isDirectory: true).appendingPathComponent("n-uf", isDirectory: true)
                        var discovered = 0
                        for slug in slugs {
                            if discovered >= maxDiscovered { break }
                            guard let slugFD = openOwnedDirectory(in: nufFD, name: slug, expectedUID: expectedUID) else { continue }
                            defer { close(slugFD) }
                            guard let readingsFD = openOwnedDirectory(in: slugFD, name: "readings", expectedUID: expectedUID) else { continue }
                            defer { close(readingsFD) }
                            guard let v2FD = openOwnedDirectory(in: readingsFD, name: "v2", expectedUID: expectedUID) else { continue }
                            close(v2FD)

                            let candidate = nufURL
                                .appendingPathComponent(slug, isDirectory: true)
                                .appendingPathComponent("readings", isDirectory: true)
                                .appendingPathComponent("v2", isDirectory: true)
                            let canon = canonicalPath(candidate.path)
                            guard seen.insert(canon).inserted else { continue }
                            result.append(URL(fileURLWithPath: canon, isDirectory: true))
                            discovered += 1
                        }
                    }
                }
            }
        }

        for store in legacyStores {
            let canon = canonicalPath(store.path)
            guard seen.insert(canon).inserted else { continue }
            result.append(store)
        }

        return result
    }

    /// Canonical realpath for deduplication; when `path` does not exist yet, resolves its deepest existing ancestor with `realpath`
    /// and appends the remaining standardized components.
    internal static func canonicalPath(_ path: String) -> String {
        if let resolved = realpath(path, nil) {
            defer { free(resolved) }
            return String(cString: resolved)
        }
        let standardized = TempFolder.unslashed(URL(fileURLWithPath: path).standardizedFileURL.path)
        var current = URL(fileURLWithPath: standardized)
        var tail: [String] = []
        while current.path != "/" {
            if let resolved = realpath(current.path, nil) {
                defer { free(resolved) }
                let base = String(cString: resolved)
                if tail.isEmpty { return base }
                let rest = tail.reversed().joined(separator: "/")
                return base == "/" ? "/" + rest : base + "/" + rest
            }
            tail.append(current.lastPathComponent)
            current.deleteLastPathComponent()
        }
        return standardized
    }

    /// Opens a single child component as a directory without following symlinks and verifies `uid == expectedUID`.
    private static func openOwnedDirectory(in parentFD: Int32, name: String, expectedUID: uid_t) -> Int32? {
        let fd = retrying { openat(parentFD, name, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC) }
        guard fd >= 0 else { return nil }
        var st = stat()
        guard fstat(fd, &st) == 0, (st.st_mode & S_IFMT) == S_IFDIR, st.st_uid == expectedUID else {
            close(fd)
            return nil
        }
        return fd
    }

    private static func isAlnum(_ b: UInt8) -> Bool {
        (0x61...0x7A).contains(b) || (0x30...0x39).contains(b)
    }
}
