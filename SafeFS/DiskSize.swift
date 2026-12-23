// SafeFS · how much disk a set of files really takes: every file counted once however many names lead to it, and, on APFS, how
// much deleting them would give back (a clone shares its blocks with its original, so its size on paper is not that).

import Foundation
#if canImport(Glibc)
import Glibc
#elseif canImport(Musl)
import Musl
#endif

public struct DiskSize: Equatable, Sendable {
    /// The files' lengths added up.
    public var logical: Int64 = 0
    /// The blocks they are given, a block shared by two clones counted for each.
    public var allocated: Int64 = 0
    /// The blocks no other file shares (`ATTR_CMNEXT_PRIVATESIZE`), so what deleting them surely gives back. A lower bound: two
    /// clones measured together each say 0 for what only they share. Where the disk doesn't say, a file's allocated size.
    public var exclusive: Int64 = 0
    public var files = 0
    public var folders = 0
    /// Names met again for a file or a folder already counted (hard links, or one place asked for twice).
    public var repeated = 0
    /// Files whose `exclusive` is their allocated size, because the disk doesn't say.
    public var unshared = 0
    /// Files and folders that couldn't be looked at: with any, the sizes are too small.
    public var unreadable = 0

    public init() {}

    /// Measures files and folders, whole trees each. No link is followed and no other disk entered (a folder on another disk than
    /// the path it was reached from is left out and counted in `unreadable`). Nothing is opened but folders. It takes as
    /// long as the tree is big: off the main thread; `cancelled` is asked now and then, and true gives nil.
    public static func measure(_ paths: [String], cancelled: () -> Bool = { false }) -> DiskSize? {
        var out = DiskSize()
        var seen = Set<Identity>()
        for path in paths {
            var next = [(path: path, disk: dev_t?.none)], looked = 0
            while let at = next.popLast() {
                looked += 1
                if looked % 256 == 1, cancelled() { return nil }
                var st = stat()
                guard lstat(at.path, &st) == 0 else { out.unreadable += 1; continue }
                if let disk = at.disk, disk != st.st_dev { out.unreadable += 1; continue }
                guard seen.insert(Identity(device: UInt64(truncatingIfNeeded: st.st_dev), file: UInt64(st.st_ino))).inserted else {
                    out.repeated += 1
                    continue
                }
                if (st.st_mode & S_IFMT) == S_IFDIR {
                    out.folders += 1
                    guard let names = names(in: at.path, being: st) else { out.unreadable += 1; continue }
                    let base = at.path.hasSuffix("/") ? at.path : at.path + "/"
                    next += names.map { (base + $0, st.st_dev) }
                    continue
                }
                let allocated = Int64(st.st_blocks) * 512
                out.files += 1
                out.logical += Int64(st.st_size)
                out.allocated += allocated
                if let own = exclusiveSize(at.path) { out.exclusive += own } else { out.exclusive += allocated; out.unshared += 1 }
            }
        }
        return out
    }

    /// A file, whatever it is called: its disk and its number there.
    private struct Identity: Hashable { var device: UInt64, file: UInt64 }

    /// The names in a folder that was just looked at (`being`), or nil when it can't be read or something else has its place by
    /// now: a link put there meanwhile is never followed.
    static func names(in folder: String, being seen: stat) -> [String]? {
        let fd = retrying { open(folder, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC) }
        guard fd >= 0 else { return nil }
        var st = stat()
        guard fstat(fd, &st) == 0, st.st_dev == seen.st_dev, st.st_ino == seen.st_ino else { close(fd); return nil }
        return names(ofOpen: fd)
    }

    /// The names in an open folder but "." and "..", nil when it can't be read. The descriptor is closed.
    static func names(ofOpen fd: Int32) -> [String]? {
        guard let dir = fdopendir(fd) else { close(fd); return nil }
        defer { closedir(dir) }
        var out: [String] = []
        while let e = readdir(dir) {
            let name = withUnsafePointer(to: &e.pointee.d_name) { p in
                p.withMemoryRebound(to: CChar.self, capacity: MemoryLayout.size(ofValue: e.pointee.d_name)) { String(cString: $0) }
            }
            if name != "." && name != ".." { out.append(name) }
        }
        return out
    }

    /// The bytes of a file no other file shares, or nil where the disk (or the system) doesn't say.
    static func exclusiveSize(_ path: String) -> Int64? {
        #if canImport(Darwin)
        var want = attrlist()
        want.bitmapcount = u_short(ATTR_BIT_MAP_COUNT)
        want.commonattr = attrgroup_t(bitPattern: Int32(bitPattern: ATTR_CMN_RETURNED_ATTRS))
        want.forkattr = attrgroup_t(ATTR_CMNEXT_PRIVATESIZE)
        // the answer: its length, which attributes came, then the size
        let head = MemoryLayout<UInt32>.size + MemoryLayout<attribute_set_t>.size
        var buf = [UInt8](repeating: 0, count: head + MemoryLayout<off_t>.size)
        let options = UInt32(FSOPT_NOFOLLOW | FSOPT_ATTR_CMN_EXTENDED)
        guard getattrlist(path, &want, &buf, buf.count, options) == 0 else { return nil }
        return buf.withUnsafeBytes { raw in
            let came = raw.loadUnaligned(fromByteOffset: MemoryLayout<UInt32>.size, as: attribute_set_t.self)
            guard raw.loadUnaligned(as: UInt32.self) >= buf.count, came.forkattr & attrgroup_t(ATTR_CMNEXT_PRIVATESIZE) != 0 else { return nil }
            return Int64(raw.loadUnaligned(fromByteOffset: head, as: off_t.self))
        }
        #else
        return nil
        #endif
    }
}
