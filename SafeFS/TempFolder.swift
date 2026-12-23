// SafeFS · the one temporary folder every program of a user agrees on, for locks two programs must both find.
//
// Never $TMPDIR: a shell, a launch agent or a check may each have another one, and a lock in two places locks nothing. The same
// answer as agent-usage's own (crates/agent-usage-collect, paths.rs), so a lock taken in Swift and one taken in Rust are one file.

import Foundation
#if canImport(Glibc)
import Glibc
#elseif canImport(Musl)
import Musl
#endif

public enum TempFolder {
    /// macOS: the user's own temporary folder as the system names it (`confstr(_CS_DARWIN_USER_TEMP_DIR)`). Linux:
    /// $XDG_RUNTIME_DIR when it is the user's own and closed to others (0700), else a folder of the user's own in /tmp, made
    /// when it isn't there. It always ends without a slash. Throws when what is there isn't this user's, or can be written to by
    /// others.
    public static func path() throws -> String {
        #if canImport(Darwin)
        var buf = [CChar](repeating: 0, count: Int(PATH_MAX))
        let n = confstr(_CS_DARWIN_USER_TEMP_DIR, &buf, buf.count)
        guard n > 1, n <= buf.count else { throw FSError(.tempFolder, "_CS_DARWIN_USER_TEMP_DIR") }
        let path = unslashed(String(decoding: buf[0..<(n - 1)].map { UInt8(bitPattern: $0) }, as: UTF8.self))
        guard isOwn(path, closed: false) else { throw FSError(.tempFolder, path, EPERM) }
        return path
        #else
        if let given = ProcessInfo.processInfo.environment["XDG_RUNTIME_DIR"].map(unslashed), given.hasPrefix("/"), isOwn(given, closed: true) {
            return given
        }
        let path = "/tmp/n-uf-au-\(geteuid())"
        if mkdir(path, 0o700) != 0, errno != EEXIST { throw FSError(.tempFolder, path) }
        guard isOwn(path, closed: false), chmod(path, 0o700) == 0 else { throw FSError(.tempFolder, path, EPERM) }
        return path
        #endif
    }

    static func unslashed(_ path: String) -> String {
        var p = path
        while p.count > 1 && p.hasSuffix("/") { p.removeLast() }
        return p
    }

    /// A plain folder (not a link) of this user's that nobody else can write to; `closed`: exactly 0700.
    static func isOwn(_ path: String, closed: Bool) -> Bool {
        var st = stat()
        guard lstat(path, &st) == 0, (st.st_mode & S_IFMT) == S_IFDIR, st.st_uid == geteuid() else { return false }
        return closed ? st.st_mode & 0o777 == 0o700 : st.st_mode & 0o022 == 0
    }
}
