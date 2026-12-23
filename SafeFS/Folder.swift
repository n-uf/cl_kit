// SafeFS · files in one folder, reached through the folder's own descriptor: nothing here follows a link, blocks on a FIFO or a
// device, or leaves a half-written file where a reader could find it.
//
// A write goes to a temporary file of its own in the same folder (made new, never through a link), reaches the disk, and only
// then takes its name in one step: `create` when the name is free, `replace` over whatever is there. A reader sees the old
// file or the new one, never a part of one. Every name is one path component; a folder's own path may lead through links (the
// system's /tmp and /var are ones), its last component may not unless the caller says so.
//
// Foundation and the C library only: it builds for app extensions and for Linux.

import Foundation
#if canImport(Glibc)
import Glibc
#elseif canImport(Musl)
import Musl
#endif

/// A step that failed: which one, on what, and the system's reason (`errno`).
public struct FSError: Error, Equatable, Sendable, CustomStringConvertible {
    public enum Step: String, Sendable {
        case openFolder, name, open, notRegular, notOwned, tooLarge, read, make, write, sync, publish, clone, remove, tempFolder
    }
    public var step: Step
    /// The file's or folder's name, never what it holds.
    public var name: String
    public var code: Int32

    public init(_ step: Step, _ name: String, _ code: Int32 = errno) { self.step = step; self.name = name; self.code = code }

    /// The name is taken (`Folder.create`, `Folder.clone`).
    public var exists: Bool { code == EEXIST }
    /// There is no such file or folder.
    public var missing: Bool { code == ENOENT }
    /// A link stood where a file or a folder was asked for.
    public var isLink: Bool { code == ELOOP }

    public var description: String { "\(step.rawValue) \(name): " + (code == 0 ? "refused" : String(cString: strerror(code))) }
}

/// An open folder. Keep it for as long as its files are worked on: it stays the same folder whatever is done to its path.
public final class Folder: Sendable {
    /// The path it was opened by, for messages.
    public let path: String
    public let descriptor: Int32

    /// Opens the folder at `path`. `followingLink`: a link as the last component is followed (off: refused).
    public init(_ path: String, followingLink: Bool = false) throws {
        self.path = path
        // with a slash at its end the system looks at a link through it
        var p = path
        while p.count > 1 && p.hasSuffix("/") { p.removeLast() }
        descriptor = retrying { open(p, O_RDONLY | O_DIRECTORY | O_CLOEXEC | (followingLink ? 0 : O_NOFOLLOW)) }
        guard descriptor >= 0 else {
            let code = errno
            // (a link opened as a folder is ENOTDIR on some systems, ELOOP on others: the same answer here)
            var st = stat()
            throw FSError(.openFolder, path, lstat(p, &st) == 0 && (st.st_mode & S_IFMT) == S_IFLNK ? ELOOP : code)
        }
    }

    deinit { close(descriptor) }

    /// A name that stays in this folder: one component, not "." or "..", no NUL.
    static func isName(_ name: String) -> Bool {
        !name.isEmpty && name != "." && name != ".." && !name.utf8.contains(0x2F) && !name.utf8.contains(0)
    }

    private func checked(_ name: String) throws -> String {
        guard Self.isName(name) else { throw FSError(.name, name, EINVAL) }
        return name
    }

    // MARK: reading

    /// A plain file's bytes, at most `max` (a larger one is refused, not cut). `owned`: refused unless it is this user's.
    public func read(_ name: String, max: Int, owned: Bool = true) throws -> Data {
        let name = try checked(name)
        let fd = retrying { openat(descriptor, name, O_RDONLY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC) }
        guard fd >= 0 else { throw FSError(.open, name) }
        defer { close(fd) }
        var st = stat()
        guard fstat(fd, &st) == 0, (st.st_mode & S_IFMT) == S_IFREG else { throw FSError(.notRegular, name, 0) }
        guard !owned || st.st_uid == geteuid() else { throw FSError(.notOwned, name, EPERM) }
        guard st.st_size <= off_t(max) else { throw FSError(.tooLarge, name, EFBIG) }
        var out = Data()
        var buf = [UInt8](repeating: 0, count: Swift.min(Swift.max(Int(st.st_size) + 1, 4096), 1 << 20))
        while true {
            let n = buf.withUnsafeMutableBytes { b in retrying { systemRead(fd, b.baseAddress!, b.count) } }
            if n < 0 { throw FSError(.read, name) }
            if n == 0 { return out }
            // (it may have grown since its size was asked)
            guard out.count + n <= max else { throw FSError(.tooLarge, name, EFBIG) }
            out.append(contentsOf: buf[0..<n])
        }
    }

    // MARK: writing

    /// Writes a new file: refused (`FSError.exists`) when anything has the name, a link included.
    public func create(_ name: String, _ data: Data, mode: mode_t = 0o600) throws {
        try publish(name, data, mode: mode, replacing: false)
    }

    /// Writes the file whole, over whatever has the name (a link there is replaced, never followed).
    public func replace(_ name: String, _ data: Data, mode: mode_t = 0o600) throws {
        try publish(name, data, mode: mode, replacing: true)
    }

    /// Takes a file (or a link itself, never what it points at) away. One that isn't there is no failure.
    public func remove(_ name: String) throws {
        let name = try checked(name)
        if unlinkat(descriptor, name, 0) != 0, errno != ENOENT { throw FSError(.remove, name) }
    }

    /// Temporary files left by a run that ended half-way go, once they are `olderThan` seconds old.
    public func sweepTemporaries(olderThan age: TimeInterval = 3600, now: Date = Date()) {
        // the open folder itself, wherever it is by now, never its path; opened anew and not dup'ed: a dup shares its place in the
        // list, so a second sweep, or one beside it, would begin where the first one stood
        let fd = retrying { openat(descriptor, ".", O_RDONLY | O_DIRECTORY | O_CLOEXEC) }
        guard fd >= 0 else { return }
        for name in DiskSize.names(ofOpen: fd) ?? [] where Self.isTemporary(name) {
            var st = stat()
            guard fstatat(descriptor, name, &st, AT_SYMLINK_NOFOLLOW) == 0, (st.st_mode & S_IFMT) == S_IFREG, st.st_uid == geteuid(),
                  now.timeIntervalSince1970 - modified(st) >= age else { continue }
            unlinkat(descriptor, name, 0)
        }
    }

    static let temporaryStart = ".safefs-", temporaryEnd = ".tmp"
    static func isTemporary(_ name: String) -> Bool { name.hasPrefix(temporaryStart) && name.hasSuffix(temporaryEnd) }
    static func temporaryName() -> String { temporaryStart + UUID().uuidString.lowercased() + temporaryEnd }

    private func publish(_ name: String, _ data: Data, mode: mode_t, replacing: Bool) throws {
        let name = try checked(name), tmp = Self.temporaryName()
        let fd = retrying { openat(descriptor, tmp, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW | O_CLOEXEC, mode) }
        guard fd >= 0 else { throw FSError(.make, name) }
        do {
            defer { close(fd) }
            // (the mode as asked, whatever the umask)
            guard fchmod(fd, mode) == 0 else { throw FSError(.make, name) }
            try Self.writeAll(fd, data, name)
            guard Self.sync(fd) else { throw FSError(.sync, name) }
        } catch {
            unlinkat(descriptor, tmp, 0)
            throw error
        }
        guard (replacing ? renameat(descriptor, tmp, descriptor, name) : takeName(tmp, name)) == 0 else {
            let failed = FSError(.publish, name)
            unlinkat(descriptor, tmp, 0)
            throw failed
        }
        // the name itself on the disk: the file is whole either way, so a file system that can't sync a folder is no failure
        _ = Self.sync(descriptor)
    }

    /// Gives a finished temporary file its name only if nothing has it.
    private func takeName(_ tmp: String, _ name: String) -> Int32 {
        #if canImport(Darwin)
        if renameatx_np(descriptor, tmp, descriptor, name, UInt32(RENAME_EXCL)) == 0 { return 0 }
        guard errno == ENOTSUP || errno == EINVAL else { return -1 }
        #endif
        guard linkat(descriptor, tmp, descriptor, name, 0) == 0 else { return -1 }
        unlinkat(descriptor, tmp, 0)
        return 0
    }

    static func writeAll(_ fd: Int32, _ data: Data, _ name: String) throws {
        try data.withUnsafeBytes { raw in
            var off = 0
            while off < raw.count {
                let n = retrying { systemWrite(fd, raw.baseAddress! + off, raw.count - off) }
                guard n > 0 else { throw FSError(.write, name) }
                off += n
            }
        }
    }

    /// Everything written to `fd` is on the disk (past the drive's own cache where the system can ask for that).
    static func sync(_ fd: Int32) -> Bool {
        #if canImport(Darwin)
        if fcntl(fd, F_FULLFSYNC) == 0 { return true }
        #endif
        return fsync(fd) == 0
    }

    // MARK: cloning

    #if canImport(Darwin)
    /// A copy that shares its blocks with the original (`fclonefileat`), at a name nothing has yet. Only a plain file, never
    /// through a link: what is cloned is the file that was opened. Fails (ENOTSUP, EXDEV) where the disk can't clone or the two
    /// are on different ones; the caller decides whether to copy instead. The clone keeps the original's mode and dates.
    public func clone(_ name: String, from source: Folder, _ original: String) throws {
        let name = try checked(name), original = try source.checked(original)
        let fd = retrying { openat(source.descriptor, original, O_RDONLY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC) }
        guard fd >= 0 else { throw FSError(.open, original) }
        defer { close(fd) }
        var st = stat()
        guard fstat(fd, &st) == 0, (st.st_mode & S_IFMT) == S_IFREG else { throw FSError(.notRegular, original, 0) }
        guard fclonefileat(fd, descriptor, name, UInt32(CLONE_NOFOLLOW)) == 0 else { throw FSError(.clone, name) }
    }
    #endif
}

// MARK: - the system's calls

// (inside a type with a `read` or a `write` of its own the plain names mean those)
func systemRead(_ fd: Int32, _ p: UnsafeMutableRawPointer, _ n: Int) -> Int { read(fd, p, n) }
func systemWrite(_ fd: Int32, _ p: UnsafeRawPointer, _ n: Int) -> Int { write(fd, p, n) }

/// A call asked again while a signal interrupts it.
func retrying<N: SignedInteger>(_ call: () -> N) -> N {
    while true {
        let n = call()
        if n != -1 || errno != EINTR { return n }
    }
}

/// When a file was last changed, in seconds since 1970.
func modified(_ st: stat) -> Double {
    #if canImport(Darwin)
    return Double(st.st_mtimespec.tv_sec) + Double(st.st_mtimespec.tv_nsec) / 1e9
    #else
    return Double(st.st_mtim.tv_sec) + Double(st.st_mtim.tv_nsec) / 1e9
    #endif
}
