// ClaudeHooks · a profile's Claude Code settings file (<folder>/settings.json), edited the way a careful person would: the
// file read with every check first (never through a link, a plain file only, writable, bounded, JSON with an object at
// the top), the change planned in memory and shown before anything is written, then written only if the file is still
// what was read, after a backup, through a temp file and an atomic rename.
//
// The user's text is kept byte for byte: an edit splices its own lines in (after the last item of an array or object, in
// the file's own indentation) and takes exactly those out again, so their keys, order, spacing and comments-free JSON stay
// as they were, and adding then removing gives the file back byte-identical. One exception: a removal that prunes takes
// an emptied list or object on its path even when the person had it empty before the add (`{"hooks": {}}` comes back
// without its `hooks`). Every plan is checked twice: the spliced text must parse, and mean exactly what the same edit
// does to the parsed file (strictly: a boolean is never a number).
//
// Refused as well: a hard-linked file (a rename would split it from its other name) and one another user owns. The write
// keeps the file's mode, extended attributes and access list, reaches the disk (F_FULLFSYNC, then the folder), and sweeps
// its own temp files left by a run that ended half-way.
//
// Generic on purpose: Waiting on you adds its hooks with it; a permissions editor appends to and removes from
// `permissions.allow` the same way. Project files (.claude/settings.json, settings.local.json) are never touched here.

import ClaudeAuth
import Foundation

public struct ClaudeSettings: Sendable {
    /// The largest settings file read (a settings file is small; one past this is refused, not cut).
    public static let max = 1 << 20

    public let path: String

    /// The profile's own settings: `<folder>/settings.json` (the default folder's is ~/.claude/settings.json).
    public init(folder: AuthFolder) { path = (folder.path as NSString).appendingPathComponent("settings.json") }
    public init(path: String) { self.path = path }

    // MARK: what an edit names

    /// One step into the JSON: an object's key or an array's index.
    public enum Key: Hashable, Sendable, ExpressibleByStringLiteral, ExpressibleByIntegerLiteral {
        case key(String), index(Int)
        public init(stringLiteral s: String) { self = .key(s) }
        public init(integerLiteral n: Int) { self = .index(n) }
    }

    /// A JSON value with its keys in order (they are written as given).
    public indirect enum Value: Equatable, Sendable {
        case string(String), int(Int), bool(Bool), null, array([Value]), object([Member])

        public struct Member: Equatable, Sendable {
            public var key: String
            public var value: Value
            public init(_ key: String, _ value: Value) { self.key = key; self.value = value }
        }

        /// As JSONSerialization gives it (to compare, or to match with `remove`'s `where`).
        public var foundation: Any {
            switch self {
            case .string(let s): return s
            case .int(let n): return NSNumber(value: n)
            case .bool(let b): return NSNumber(value: b)
            case .null: return NSNull()
            case .array(let a): return a.map(\.foundation)
            case .object(let o): return Dictionary(o.map { ($0.key, $0.value.foundation) }, uniquingKeysWith: { _, last in last })
            }
        }
    }

    public enum Edit {
        /// Append the value to the array at the path. Missing keys on the way are made (objects, then the array); an
        /// existing one of another kind is refused (`wrongShape`).
        case append([Key], Value)
        /// Take out the array's elements that match (each as JSONSerialization reads it). With `prune`, an array this
        /// leaves empty goes too, and then each object above it on the path that is left empty (never the top object, and
        /// never past an array). A path that isn't there, or isn't an array, is nothing to remove.
        case remove([Key], where: (Any) -> Bool, prune: Bool)
    }

    // MARK: refusals

    public enum Refusal: Error, Equatable {
        case noFolder, link, hardLink, notRegular, notOwned, readOnly, tooLarge, unreadable, notJSON, notObject, wrongShape([Key]),
             unsafeEdit, changedMeanwhile, backupFailed, writeFailed

        /// A short plain reason, naming no app.
        public var reason: String {
            switch self {
            case .noFolder: return "The Claude Code folder isn't there."
            case .link: return "settings.json is a link to another file; it is left as it is."
            case .hardLink: return "settings.json is shared with another file name (a hard link); it is left as it is."
            case .notOwned: return "settings.json belongs to another user."
            case .notRegular: return "settings.json isn't a plain file."
            case .readOnly: return "settings.json (or its folder) can't be written."
            case .tooLarge: return "settings.json is larger than a settings file should be."
            case .unreadable: return "settings.json couldn't be read."
            case .notJSON: return "settings.json isn't valid JSON, so it is left as it is."
            case .notObject: return "settings.json doesn't hold a JSON object."
            case .wrongShape(let path): return "settings.json has \(Self.name(path)) in a form this change doesn't expect."
            case .unsafeEdit: return "The change couldn't be made without touching the rest of settings.json."
            case .changedMeanwhile: return "settings.json changed in the meantime; nothing was written."
            case .backupFailed: return "A copy of settings.json couldn't be kept, so nothing was written."
            case .writeFailed: return "settings.json couldn't be written."
            }
        }

        static func name(_ path: [Key]) -> String {
            path.map { if case .key(let k) = $0 { return k } else if case .index(let i) = $0 { return String(i) }; return "" }
                .joined(separator: ".")
        }
    }

    // MARK: a change

    public struct Change: Equatable, Sendable {
        public let path: String
        /// The file as it was read; nil: there was none.
        public let before: Data?
        /// The file as it will be written.
        public let after: Data
        /// The exact text put in and taken out, piece by piece.
        public let added: [String]
        public let removed: [String]
        /// Nothing to write.
        public var isEmpty: Bool { after == (before ?? Data()) }
    }

    /// The file's object, read with every check; nil: no file yet.
    public func value() throws -> [String: Any]? {
        guard let data = try read().data, !Self.blank(data) else { return nil }
        guard JSONText.parse(Array(data)) != nil,
              let any = try? JSONSerialization.jsonObject(with: data, options: .fragmentsAllowed) else { throw Refusal.notJSON }
        guard let o = any as? [String: Any] else { throw Refusal.notObject }
        return o
    }

    /// The edits made in memory: the file read with every check, nothing written.
    public func plan(_ edits: [Edit]) throws -> Change {
        let before = try read().data
        return try Self.plan(edits, on: before, path: path)
    }

    /// Writes a planned change, only if the file is still what the plan read: the backup first (owner only, the file as
    /// it was; none when there was no file), then a temp file beside it (its mode kept, owner-only when new) renamed over
    /// it. An empty change writes nothing.
    public func apply(_ change: Change, backup: URL?) throws {
        guard !change.isEmpty else { return }
        let first = try read()
        guard first.data == change.before else { throw Refusal.changedMeanwhile }
        if let backup, let before = change.before {
            guard SignInScript.write(before, to: backup, mode: 0o600) else { throw Refusal.backupFailed }
        }
        let dir = (path as NSString).deletingLastPathComponent
        let name = (path as NSString).lastPathComponent
        Self.sweepTemps(dir: dir, name: name)
        let tmp = (dir as NSString).appendingPathComponent(".\(name).\(getpid()).\(UUID().uuidString.prefix(8)).tmp")
        let mode = first.mode ?? 0o600
        let fd = open(tmp, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW, mode)
        guard fd >= 0 else { throw Refusal.writeFailed }
        let ok = fchmod(fd, mode) == 0 && change.after.withUnsafeBytes { raw -> Bool in
            var off = 0
            while off < raw.count {
                let n = Darwin.write(fd, raw.baseAddress! + off, raw.count - off)
                if n <= 0 { return false }
                off += n
            }
            return true
        }
        // the file's extended attributes and access list go with it, never through a link (its owner is this user:
        // `notOwned` otherwise), before it all reaches the disk
        if ok, change.before != nil { _ = copyfile(path, tmp, nil, copyfile_flags_t(COPYFILE_ACL | COPYFILE_XATTR | COPYFILE_NOFOLLOW_SRC)) }
        let synced = ok && (fcntl(fd, F_FULLFSYNC) == 0 || fsync(fd) == 0)
        close(fd)
        guard synced else { unlink(tmp); throw Refusal.writeFailed }
        // the last look: still the file the plan read
        guard (try? read().data) == change.before else { unlink(tmp); throw Refusal.changedMeanwhile }
        guard rename(tmp, path) == 0 else { unlink(tmp); throw Refusal.writeFailed }
        // the rename itself on disk
        let dfd = open(dir, O_RDONLY)
        if dfd >= 0 { _ = fcntl(dfd, F_FULLFSYNC) == 0 || fsync(dfd) == 0; close(dfd) }
    }

    /// Temp files of this writer left by a run that ended half-way (an hour old or more) go.
    static func sweepTemps(dir: String, name: String) {
        let now = Date().timeIntervalSince1970
        for f in (try? FileManager.default.contentsOfDirectory(atPath: dir)) ?? [] where f.hasPrefix(".\(name).") && f.hasSuffix(".tmp") {
            let p = (dir as NSString).appendingPathComponent(f)
            var st = stat()
            guard lstat(p, &st) == 0, (st.st_mode & S_IFMT) == S_IFREG, st.st_uid == geteuid(),
                  now - Double(st.st_mtimespec.tv_sec) >= 3600 else { continue }
            unlink(p)
        }
    }

    /// The same JSON, strictly: a boolean is never a number (true isn't 1), keys and order of arrays as they are.
    static func same(_ a: Any, _ b: Any) -> Bool {
        switch (a, b) {
        case let (x as [String: Any], y as [String: Any]):
            return x.count == y.count && x.allSatisfy { k, v in y[k].map { same(v, $0) } ?? false }
        case let (x as [Any], y as [Any]):
            return x.count == y.count && zip(x, y).allSatisfy { same($0, $1) }
        case let (x as NSNumber, y as NSNumber):
            let bx = CFGetTypeID(x) == CFBooleanGetTypeID(), by = CFGetTypeID(y) == CFBooleanGetTypeID()
            return bx == by && x == y
        case let (x as String, y as String):
            return x == y
        case (is NSNull, is NSNull):
            return true
        default:
            return false
        }
    }

    // MARK: reading, with every check

    struct Read { var data: Data?; var mode: mode_t? }

    func read() throws -> Read {
        let dir = (path as NSString).deletingLastPathComponent
        var d = stat()
        guard stat(dir, &d) == 0, (d.st_mode & S_IFMT) == S_IFDIR else { throw Refusal.noFolder }
        var l = stat()
        if lstat(path, &l) != 0 {
            guard errno == ENOENT else { throw Refusal.unreadable }
            guard access(dir, W_OK) == 0 else { throw Refusal.readOnly }
            return Read(data: nil, mode: nil)
        }
        if (l.st_mode & S_IFMT) == S_IFLNK { throw Refusal.link }
        guard (l.st_mode & S_IFMT) == S_IFREG else { throw Refusal.notRegular }
        // a rename would split a hard-linked file in two, and hand another user's file to this one
        guard l.st_nlink <= 1 else { throw Refusal.hardLink }
        guard l.st_uid == geteuid() else { throw Refusal.notOwned }
        guard l.st_size <= off_t(Self.max) else { throw Refusal.tooLarge }
        let fd = open(path, O_RDONLY | O_NONBLOCK | O_NOFOLLOW)
        guard fd >= 0 else { throw errno == ELOOP ? Refusal.link : Refusal.unreadable }
        let h = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        var st = stat()
        guard fstat(fd, &st) == 0, (st.st_mode & S_IFMT) == S_IFREG, st.st_ino == l.st_ino, st.st_dev == l.st_dev else {
            throw Refusal.notRegular
        }
        guard st.st_size <= off_t(Self.max) else { throw Refusal.tooLarge }
        guard let data = try? h.read(upToCount: Self.max + 1) else { throw Refusal.unreadable }
        guard data.count <= Self.max else { throw Refusal.tooLarge }
        let immutable = UInt32(UF_IMMUTABLE) | UInt32(SF_IMMUTABLE) | UInt32(UF_APPEND) | UInt32(SF_APPEND)
        guard access(path, W_OK) == 0, access(dir, W_OK) == 0, st.st_flags & immutable == 0 else { throw Refusal.readOnly }
        return Read(data: data, mode: st.st_mode & 0o777)
    }

    static func blank(_ data: Data) -> Bool { data.allSatisfy { $0 == 0x20 || $0 == 0x09 || $0 == 0x0A || $0 == 0x0D } }

    // MARK: planning

    static func plan(_ edits: [Edit], on before: Data?, path: String) throws -> Change {
        // no file, or only blanks: an empty object to start from (written only if an edit adds something)
        let start: [UInt8] = before.map { blank($0) ? Array("{}\n".utf8) : Array($0) } ?? Array("{}\n".utf8)
        guard let root = JSONText.parse(start) else { throw Refusal.notJSON }
        guard case .object = root.kind else { throw Refusal.notObject }
        guard var expected: Any = try? JSONSerialization.jsonObject(with: Data(start)), expected is [String: Any] else {
            throw Refusal.notJSON
        }
        var text = JSONText(bytes: start)
        var added: [String] = [], removed: [String] = []
        for edit in edits {
            switch edit {
            case .append(let keys, let value):
                guard let e = Semantic.appending(expected, keys[...], value.foundation) else { throw Refusal.wrongShape(keys) }
                expected = e
                added.append(try text.append(keys, value))
            case .remove(let keys, let match, let prune):
                expected = Semantic.removing(expected, keys[...], match, prune).value
                removed += text.remove(keys, where: match, prune: prune)
            }
        }
        let after = Data(text.bytes)
        guard let got = try? JSONSerialization.jsonObject(with: after), same(got, expected) else { throw Refusal.unsafeEdit }
        if text.bytes == start {
            return Change(path: path, before: before, after: before ?? Data(), added: [], removed: [])
        }
        return Change(path: path, before: before, after: after, added: added.filter { !$0.isEmpty }, removed: removed)
    }

    /// The same edits on the parsed file: what the spliced text must mean.
    enum Semantic {
        /// nil: a key on the way, or the end, is there in another form.
        static func appending(_ v: Any?, _ path: ArraySlice<Key>, _ value: Any) -> Any? {
            guard let k = path.first else {
                if v == nil { return [value] }
                guard let a = v as? [Any] else { return nil }
                return a + [value]
            }
            switch k {
            case .key(let name):
                var o: [String: Any] = [:]
                if let v { guard let d = v as? [String: Any] else { return nil }; o = d }
                guard let inner = appending(o[name], path.dropFirst(), value) else { return nil }
                o[name] = inner
                return o
            case .index(let i):
                guard var a = v as? [Any], a.indices.contains(i), let inner = appending(a[i], path.dropFirst(), value) else { return nil }
                a[i] = inner
                return a
            }
        }

        /// gone: this value was left empty by the removal and is to be pruned by its holder.
        static func removing(_ v: Any, _ path: ArraySlice<Key>, _ match: (Any) -> Bool, _ prune: Bool) -> (value: Any, gone: Bool) {
            guard let k = path.first else {
                guard let a = v as? [Any] else { return (v, false) }
                let kept = a.filter { !match($0) }
                return (kept, prune && kept.isEmpty && kept.count != a.count)
            }
            switch k {
            case .key(let name):
                guard var o = v as? [String: Any], let inner = o[name] else { return (v, false) }
                let r = removing(inner, path.dropFirst(), match, prune)
                if r.gone { o[name] = nil; return (o, o.isEmpty) }
                o[name] = r.value
                return (o, false)
            case .index(let i):
                guard var a = v as? [Any], a.indices.contains(i) else { return (v, false) }
                a[i] = removing(a[i], path.dropFirst(), match, prune).value   // never pruned past an array
                return (a, false)
            }
        }
    }
}

// MARK: - the text, edited in place

/// JSON text with each value's byte range, edited by splicing: what isn't edited stays byte for byte.
struct JSONText {
    var bytes: [UInt8]

    struct Node {
        enum Kind { case object([Member]), array([Node]), scalar }
        var kind: Kind
        /// From the value's first byte to just past its last.
        var start: Int, end: Int
    }

    struct Member {
        var key: String
        /// The key's opening quote.
        var start: Int
        var value: Node
    }

    // MARK: parse

    /// Strict JSON (a UTF-8 byte order mark allowed first), or nil.
    static func parse(_ b: [UInt8]) -> Node? {
        var p = Parser(b: b, i: b.starts(with: [0xEF, 0xBB, 0xBF]) ? 3 : 0)
        p.ws()
        guard let n = p.value(depth: 0) else { return nil }
        p.ws()
        return p.i == b.count ? n : nil
    }

    struct Parser {
        let b: [UInt8]
        var i: Int

        mutating func ws() { while i < b.count, b[i] == 0x20 || b[i] == 0x09 || b[i] == 0x0A || b[i] == 0x0D { i += 1 } }

        func at(_ c: Character) -> Bool { i < b.count && b[i] == c.asciiValue! }

        mutating func value(depth: Int) -> Node? {
            guard depth < 256, i < b.count else { return nil }
            let s = i
            if at("{") {
                i += 1; ws()
                var members: [Member] = []
                if at("}") { i += 1; return Node(kind: .object([]), start: s, end: i) }
                while true {
                    ws()
                    let ks = i
                    guard let key = string() else { return nil }
                    ws()
                    guard at(":") else { return nil }
                    i += 1; ws()
                    guard let v = value(depth: depth + 1) else { return nil }
                    members.append(Member(key: key, start: ks, value: v))
                    ws()
                    if at(",") { i += 1; continue }
                    if at("}") { i += 1; return Node(kind: .object(members), start: s, end: i) }
                    return nil
                }
            }
            if at("[") {
                i += 1; ws()
                var items: [Node] = []
                if at("]") { i += 1; return Node(kind: .array([]), start: s, end: i) }
                while true {
                    ws()
                    guard let v = value(depth: depth + 1) else { return nil }
                    items.append(v)
                    ws()
                    if at(",") { i += 1; continue }
                    if at("]") { i += 1; return Node(kind: .array(items), start: s, end: i) }
                    return nil
                }
            }
            if at("\"") { return string() == nil ? nil : Node(kind: .scalar, start: s, end: i) }
            for word in ["true", "false", "null"] where b[i...].starts(with: Array(word.utf8)) {
                i += word.utf8.count
                return Node(kind: .scalar, start: s, end: i)
            }
            return number() ? Node(kind: .scalar, start: s, end: i) : nil
        }

        mutating func digits() -> Int { let s = i; while i < b.count, b[i] >= 0x30, b[i] <= 0x39 { i += 1 }; return i - s }

        mutating func number() -> Bool {
            if at("-") { i += 1 }
            if at("0") { i += 1 } else if digits() == 0 { return false }
            if at(".") { i += 1; guard digits() > 0 else { return false } }
            if at("e") || at("E") {
                i += 1
                if at("+") || at("-") { i += 1 }
                guard digits() > 0 else { return false }
            }
            return true
        }

        /// A string, decoded; nil if it isn't one.
        mutating func string() -> String? {
            guard at("\"") else { return nil }
            i += 1
            var out: [UInt8] = []
            func hex4() -> UInt32? {
                guard i + 4 <= b.count, let s = String(bytes: b[i..<i + 4], encoding: .ascii), let v = UInt32(s, radix: 16) else { return nil }
                return v
            }
            while i < b.count {
                let c = b[i]
                if c == 0x22 { i += 1; return String(decoding: out, as: UTF8.self) }
                if c < 0x20 { return nil }
                guard c == 0x5C else { out.append(c); i += 1; continue }
                i += 1
                guard i < b.count else { return nil }
                switch b[i] {
                case 0x22, 0x5C, 0x2F: out.append(b[i])
                case UInt8(ascii: "b"): out.append(0x08)
                case UInt8(ascii: "f"): out.append(0x0C)
                case UInt8(ascii: "n"): out.append(0x0A)
                case UInt8(ascii: "r"): out.append(0x0D)
                case UInt8(ascii: "t"): out.append(0x09)
                case UInt8(ascii: "u"):
                    i += 1
                    guard var u = hex4() else { return nil }
                    i += 3
                    if (0xD800..<0xDC00).contains(u), i + 2 < b.count, b[i + 1] == 0x5C, b[i + 2] == UInt8(ascii: "u") {
                        i += 3
                        guard let lo = hex4() else { return nil }
                        i += 3
                        u = (0xDC00..<0xE000).contains(lo) ? 0x10000 + ((u - 0xD800) << 10) + (lo - 0xDC00) : 0xFFFD
                    }
                    out += Array(String(Unicode.Scalar(u).map(Character.init) ?? "\u{FFFD}").utf8)
                default: return nil
                }
                i += 1
            }
            return nil
        }
    }

    // MARK: layout

    /// The file's line ending: CRLF when it uses one.
    var newline: [UInt8] {
        for k in bytes.indices.dropFirst() where bytes[k] == 0x0A { return bytes[k - 1] == 0x0D ? [0x0D, 0x0A] : [0x0A] }
        return [0x0A]
    }

    /// One level of indentation: the top object's first key's, else two spaces.
    func unit(_ root: Node) -> [UInt8] {
        if case .object(let m) = root.kind, let first = m.first, let ind = Self.lineIndent(bytes, before: first.start), !ind.isEmpty {
            return ind
        }
        return Array("  ".utf8)
    }

    /// The blanks from the line's start to `p`, when only blanks are before it on its line.
    static func lineIndent(_ b: [UInt8], before p: Int) -> [UInt8]? {
        var j = p
        while j > 0, b[j - 1] == 0x20 || b[j - 1] == 0x09 { j -= 1 }
        return j == 0 || b[j - 1] == 0x0A ? Array(b[j..<p]) : nil
    }

    /// The blanks at the start of the line `p` is on.
    static func leading(_ b: [UInt8], of p: Int) -> [UInt8] {
        var j = p
        while j > 0, b[j - 1] != 0x0A { j -= 1 }
        var k = j
        while k < b.count, b[k] == 0x20 || b[k] == 0x09 { k += 1 }
        return Array(b[j..<k])
    }

    // MARK: render

    static func quoted(_ s: String) -> [UInt8] {
        var out: [UInt8] = [0x22]
        for c in s.utf8 {
            switch c {
            case 0x22: out += [0x5C, 0x22]
            case 0x5C: out += [0x5C, 0x5C]
            case 0x0A: out += [0x5C, UInt8(ascii: "n")]
            case 0x0D: out += [0x5C, UInt8(ascii: "r")]
            case 0x09: out += [0x5C, UInt8(ascii: "t")]
            case ..<0x20: out += Array(String(format: "\\u%04x", Int(c)).utf8)
            default: out.append(c)
            }
        }
        return out + [0x22]
    }

    /// A value's text: on lines at `indent` (its first line already placed), or on one line when `indent` is nil.
    static func render(_ v: ClaudeSettings.Value, indent: [UInt8]?, unit: [UInt8], nl: [UInt8]) -> [UInt8] {
        func list(_ open: UInt8, _ close: UInt8, _ parts: [(ClaudeSettings.Value, String?)]) -> [UInt8] {
            if parts.isEmpty { return [open, close] }
            let inner = indent.map { $0 + unit }
            let items = parts.map { part -> [UInt8] in
                (part.1.map { quoted($0) + Array(": ".utf8) } ?? []) + render(part.0, indent: inner, unit: unit, nl: nl)
            }
            guard let indent, let inner else { return [open] + Array(items.joined(separator: Array(", ".utf8))) + [close] }
            return [open] + nl + inner + Array(items.joined(separator: [0x2C] + nl + inner)) + nl + indent + [close]
        }
        switch v {
        case .string(let s): return quoted(s)
        case .int(let n): return Array(String(n).utf8)
        case .bool(let b): return Array((b ? "true" : "false").utf8)
        case .null: return Array("null".utf8)
        case .array(let a): return list(0x5B, 0x5D, a.map { ($0, nil) })
        case .object(let o): return list(0x7B, 0x7D, o.map { ($0.value, $0.key) })
        }
    }

    // MARK: find

    /// How a node is held: the top, an object's member, or an array's element.
    enum Holder { case top, member(Node, Int), element(Node, Int) }

    /// The nodes along a path, each with its holder; stops early where the path isn't there (`complete` false), and
    /// `wrong` is the key where a value of the wrong kind stood in the way.
    func walk(_ root: Node, _ path: [ClaudeSettings.Key]) -> (chain: [(Node, Holder)], complete: Bool, wrong: Bool) {
        var chain: [(Node, Holder)] = [(root, .top)]
        for k in path {
            let cur = chain.last!.0
            switch (k, cur.kind) {
            case (.key(let name), .object(let ms)):
                guard let j = ms.lastIndex(where: { $0.key == name }) else { return (chain, false, false) }
                chain.append((ms[j].value, .member(cur, j)))
            case (.index(let n), .array(let items)):
                guard items.indices.contains(n) else { return (chain, false, true) }
                chain.append((items[n], .element(cur, n)))
            default:
                return (chain, false, true)
            }
        }
        return (chain, true, false)
    }

    /// The item spans of a container: an object's members from key to value's end, or an array's elements.
    static func spans(_ n: Node) -> [Range<Int>] {
        switch n.kind {
        case .object(let ms): return ms.map { $0.start..<$0.value.end }
        case .array(let items): return items.map { $0.start..<$0.end }
        case .scalar: return []
        }
    }

    // MARK: splice

    mutating func splice(_ r: Range<Int>, _ text: [UInt8]) -> String {
        let gone = String(decoding: bytes[r], as: UTF8.self)
        bytes.replaceSubrange(r, with: text)
        return gone
    }

    /// Adds `item` (rendered at an indent) as the container's last item, in the container's own layout. The text put in.
    mutating func insert(into c: Node, _ item: ([UInt8]?) -> [UInt8], unit: [UInt8]) -> String {
        let nl = newline, spans = Self.spans(c)
        let r: Range<Int>, text: [UInt8]
        if let last = spans.last {
            if let ind = Self.lineIndent(bytes, before: last.lowerBound) {
                text = [0x2C] + nl + ind + item(ind)
            } else {
                text = Array(", ".utf8) + item(nil)
            }
            r = last.upperBound..<last.upperBound
        } else {
            let close = c.end - 1
            let ci = Self.lineIndent(bytes, before: close) ?? Self.leading(bytes, of: c.start)
            let inner = ci + unit
            text = nl + inner + item(inner) + nl + ci
            r = c.start + 1..<close
        }
        _ = splice(r, text)
        return String(decoding: text, as: UTF8.self)
    }

    /// Takes the container's item `i` out with its comma. The text taken out.
    mutating func cut(_ c: Node, _ i: Int) -> String {
        let spans = Self.spans(c)
        if spans.count == 1 { return splice(c.start + 1..<c.end - 1, []) }
        if i > 0 { return splice(spans[i - 1].upperBound..<spans[i].upperBound, []) }
        return splice(spans[0].lowerBound..<spans[1].lowerBound, [])
    }

    mutating func append(_ path: [ClaudeSettings.Key], _ value: ClaudeSettings.Value) throws -> String {
        guard let root = Self.parse(bytes) else { throw ClaudeSettings.Refusal.notJSON }
        let u = unit(root), nl = newline
        let w = walk(root, path)
        let cur = w.chain.last!.0
        if w.complete {
            guard case .array = cur.kind else { throw ClaudeSettings.Refusal.wrongShape(path) }
            return insert(into: cur, { Self.render(value, indent: $0, unit: u, nl: nl) }, unit: u)
        }
        // made from here: the keys left as objects, the array last
        let rest = path[(w.chain.count - 1)...]
        guard !w.wrong, case .object = cur.kind, case .key(let first) = rest.first!,
              rest.dropFirst().allSatisfy({ if case .key = $0 { return true }; return false }) else {
            throw ClaudeSettings.Refusal.wrongShape(path)
        }
        var made = ClaudeSettings.Value.array([value])
        for k in rest.dropFirst().reversed() { if case .key(let name) = k { made = .object([.init(name, made)]) } }
        let member = made
        return insert(into: cur, { Self.quoted(first) + Array(": ".utf8) + Self.render(member, indent: $0, unit: u, nl: nl) }, unit: u)
    }

    mutating func remove(_ path: [ClaudeSettings.Key], where match: (Any) -> Bool, prune: Bool) -> [String] {
        var out: [String] = []
        var emptied = false
        while let root = Self.parse(bytes) {
            let w = walk(root, path)
            guard w.complete, case .array(let items) = w.chain.last!.0.kind else { break }
            guard let i = items.lastIndex(where: { n in
                (try? JSONSerialization.jsonObject(with: Data(bytes[n.start..<n.end]), options: .fragmentsAllowed)).map(match) ?? false
            }) else { break }
            out.append(cut(w.chain.last!.0, i))
            emptied = items.count == 1
        }
        guard prune, emptied else { return out }
        // the emptied array's member goes, then each object above it left empty, up to (never) the top or an array
        var depth = path.count
        while depth > 0, let root = Self.parse(bytes) {
            let w = walk(root, Array(path[..<depth]))
            guard w.complete, case .member(let holder, let j) = w.chain.last!.1 else { break }
            out.append(cut(holder, j))
            guard case .object(let ms) = holder.kind, ms.count == 1, w.chain.count >= 2,
                  case .member = w.chain[w.chain.count - 2].1 else { break }
            depth -= 1
        }
        return out
    }
}
