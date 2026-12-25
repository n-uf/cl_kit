// SafeNet · the system's own URL cache, kept empty. The process's shared session may keep a request with its headers, and what they
// carry, in a database on the disk (~/Library/Caches/<bundle id>/Cache.db). A program calls `hardenProcessCaches` as it starts:
// nothing is kept from then on, and what an earlier version left there goes.
//
// (functions of the module itself: a type named SafeNet would hide the module's name, and `SafeNet.PublicClient` would name nothing)

import Darwin
import Foundation

/// The process's shared URL cache keeps nothing, in memory or on the disk, whoever would use it.
public func disableSharedURLCache() {
    URLCache.shared = URLCache(memoryCapacity: 0, diskCapacity: 0, directory: nil)
}

/// The database the shared cache keeps requests in, with its side files.
public let legacyCacheFiles = ["Cache.db", "Cache.db-journal", "Cache.db-wal", "Cache.db-shm"]

/// Removes that database from the cache folder of each bundle id: those four files only, and nothing through a link (neither a
/// folder that is a link nor a file that is one). The files that are still there because the system refused, for the app to tell of.
@discardableResult
public func purgeLegacyURLCaches(in cachesDirectory: URL? = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first,
                                 bundleIDs: [String]) -> [URL] {
    guard let cachesDirectory else { return [] }
    var left: [URL] = []
    // (a name of one part only: "" and ".." would be other folders than a bundle's. By its bytes, as the system reads it: a slash with
    // a combining mark after it is another Character, and still a slash)
    for id in bundleIDs where !id.isEmpty && id != "." && id != ".." && !id.utf8.contains(0x2F) && !id.utf8.contains(0) {
        let folder = cachesDirectory.appendingPathComponent(id, isDirectory: true)
        // (held open: what is looked at and removed is in this very folder, whatever takes its name meanwhile)
        let dirfd = open(folder.path, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
        guard dirfd >= 0 else { continue }
        defer { close(dirfd) }
        for name in legacyCacheFiles {
            var st = stat()
            guard fstatat(dirfd, name, &st, AT_SYMLINK_NOFOLLOW) == 0, (st.st_mode & S_IFMT) == S_IFREG else { continue }
            // (ENOENT: another program of the app's, starting at the same time, was first)
            if unlinkat(dirfd, name, 0) != 0, errno != ENOENT { left.append(folder.appendingPathComponent(name, isDirectory: false)) }
        }
    }
    return left
}

/// Both, first thing in a program: the shared cache off, then what earlier versions of `bundleIDs` left in theirs removed.
@discardableResult
public func hardenProcessCaches(bundleIDs: [String] = [],
                                in cachesDirectory: URL? = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first) -> [URL] {
    disableSharedURLCache()
    return bundleIDs.isEmpty ? [] : purgeLegacyURLCaches(in: cachesDirectory, bundleIDs: bundleIDs)
}
