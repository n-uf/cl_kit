// SafeNet · the system's own URL cache, kept empty. The process's shared session may keep a request with its headers, and what they
// carry, in a database on the disk (~/Library/Caches/<bundle id>/Cache.db). A program calls `hardenProcessCaches` as it starts:
// nothing is kept from then on, and what an earlier version left there goes.

import Darwin
import Foundation

public enum SafeNet {
    /// The process's shared URL cache keeps nothing, in memory or on the disk, whoever would use it.
    public static func disableSharedURLCache() {
        URLCache.shared = URLCache(memoryCapacity: 0, diskCapacity: 0, directory: nil)
    }

    /// The database the shared cache keeps requests in, with its side files.
    static let legacyCacheFiles = ["Cache.db", "Cache.db-journal", "Cache.db-wal", "Cache.db-shm"]

    /// Removes that database from the cache folder of each bundle id: those four files only, and nothing through a link (neither a
    /// folder that is a link nor a file that is one). The files that are still there because the system refused, for the app to tell of.
    @discardableResult
    public static func purgeLegacyURLCaches(in cachesDirectory: URL? = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first,
                                            bundleIDs: [String]) -> [URL] {
        guard let cachesDirectory else { return [] }
        func isKind(_ kind: mode_t, _ path: String) -> Bool {
            var st = stat()
            return lstat(path, &st) == 0 && st.st_mode & S_IFMT == kind
        }
        var left: [URL] = []
        // (a name of one part only: "" and ".." would be other folders than a bundle's)
        for id in bundleIDs where !id.isEmpty && id != "." && id != ".." && !id.contains("/") && !id.contains("\0") {
            let folder = cachesDirectory.appendingPathComponent(id, isDirectory: true)
            guard isKind(S_IFDIR, folder.path) else { continue }
            for name in legacyCacheFiles {
                let file = folder.appendingPathComponent(name, isDirectory: false)
                guard isKind(S_IFREG, file.path) else { continue }
                // (ENOENT: another program of the app's, starting at the same time, was first)
                if unlink(file.path) != 0, errno != ENOENT { left.append(file) }
            }
        }
        return left
    }

    /// Both, first thing in a program: the shared cache off, then what earlier versions of `bundleIDs` left in theirs removed.
    @discardableResult
    public static func hardenProcessCaches(bundleIDs: [String] = [],
                                           in cachesDirectory: URL? = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first) -> [URL] {
        disableSharedURLCache()
        return bundleIDs.isEmpty ? [] : purgeLegacyURLCaches(in: cachesDirectory, bundleIDs: bundleIDs)
    }
}
