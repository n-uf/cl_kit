// ClaudeHooks · Waiting on you: a profile's Claude Code sessions that wait for the person, a permission, a question or a
// turn that has finished, as rows an app lists under the profile's usage.
//
// Where the rows come from: hooks in the profile's settings.json (WaitingHooks.swift) run one small helper, which appends
// one line per event to a log in the app's folder; Claude Code's own sessions/<pid>.json says what a session is doing
// now. This file reads the log (bounded, from where it left off, partial lines kept), folds it into rows with a pure
// reducer and an injected clock, and drops a row once Claude Code shows it is over: a clearing event (a prompt sent, a
// tool batch done, the session ended), the process gone, its status file gone or saying it moved on, or an hour.
//
// What isn't seen, said plainly: an ask answered in under about 6 s never shows (Claude Code tells hooks only after
// that); `since` is when it told them, not the ask itself; a tool approved shows until its batch is done when the status
// file can't say; a subagent's own ask is cleared by the session's batch or its status, never by the subagent's batch,
// and a background subagent's ask can't be told apart from the session's;
// cloud, SSH and --bare sessions aren't covered; and a profile whose settings switch hooks off has none. A status counts
// from when it was set (`statusUpdatedAt`, else the file's modification time), only once the row had begun.
//
// Kept per row: the session's id, its folder, the reason, the time, the pid and whether a person is attached. Never a
// message, a prompt, a tool's input, an answer or a transcript's path; nothing is logged or posted from here.

import ClaudeAuth
import Foundation

public enum Waiting {
    /// A row's age past which it goes, whatever else says (a session that died without a word).
    public static let expiry: TimeInterval = 3600
    /// At launch, only rows younger than this are new enough to tell the person about.
    public static let launchWindow: TimeInterval = 120

    // MARK: the rows

    public enum Reason: String, CaseIterable, Equatable, Sendable {
        /// Claude Code asks to run a tool (or a worker of it does).
        case needsPermission
        /// Claude Code asks a question (a dialog or a link to open, or an agent waiting for input).
        case question
        /// The turn is done.
        case finished
        /// The turn is done, its background tasks still running.
        case paused
        /// The turn ended on an error.
        case failed

        /// The person is needed: a permission or a question (finished, paused and failed don't count).
        public var needsYou: Bool { self == .needsPermission || self == .question }
    }

    /// One line of the log: one hook event, as the helper wrote it.
    public struct Event: Equatable, Sendable {
        public enum Kind: Equatable, Sendable { case wait(Reason), clear }

        public var time: Date
        /// Claude Code's event name (Notification, Stop, PostToolBatch, …).
        public var hook: String
        public var kind: Kind
        public var session: String
        public var pid: Int32?
        public var attended: Bool?
        public var cwd: String

        public init(time: Date, hook: String, kind: Kind, session: String, pid: Int32? = nil, attended: Bool? = nil, cwd: String = "") {
            self.time = time; self.hook = hook; self.kind = kind; self.session = session
            self.pid = pid; self.attended = attended; self.cwd = cwd
        }

        /// A line's most bytes, its newline included (one write the system appends whole).
        public static let maxLine = 512

        /// The helper's line: `w1`, the time in milliseconds, the event, the reason (or `clear`), the session, the pid,
        /// attended (1, 0 or empty) and the folder with %, tab, CR and LF escaped, tab-separated. nil: not such a line.
        public static func parse<S: StringProtocol>(_ line: S) -> Event? {
            guard line.utf8.count < maxLine else { return nil }
            let f = String(line).split(separator: Character("\t"), omittingEmptySubsequences: false).map(String.init)
            guard f.count == 8, f[0] == "w1", let ms = Int64(f[1]), ms > 0 else { return nil }
            let hook = f[2], session = f[4]
            guard (1...32).contains(hook.count), hook.allSatisfy({ $0.isASCII && $0.isLetter }),
                  (1...64).contains(session.count),
                  session.unicodeScalars.allSatisfy({ CharacterSet.alphanumerics.contains($0) && $0.isASCII || $0 == "-" || $0 == "_" })
            else { return nil }
            let kind: Kind
            if f[3] == "clear" { kind = .clear } else if let r = Reason(rawValue: f[3]) { kind = .wait(r) } else { return nil }
            var pid: Int32?
            if !f[5].isEmpty { guard let p = Int32(f[5]), p > 0 else { return nil }; pid = p }
            let attended: Bool? = f[6] == "1" ? true : f[6] == "0" ? false : nil
            return Event(time: Date(timeIntervalSince1970: Double(ms) / 1000), hook: hook, kind: kind, session: session,
                         pid: pid, attended: attended, cwd: unescape(f[7]))
        }

        /// The event as the helper writes it (without the newline).
        public var line: String {
            let what: String
            switch kind { case .clear: what = "clear"; case .wait(let r): what = r.rawValue }
            let ms = Int64((time.timeIntervalSince1970 * 1000).rounded())
            let att = attended.map { $0 ? "1" : "0" } ?? ""
            return ["w1", String(ms), hook, what, session, pid.map(String.init) ?? "", att, Self.escape(cwd)].joined(separator: "\t")
        }

        static func escape(_ s: String) -> String {
            s.replacingOccurrences(of: "%", with: "%25").replacingOccurrences(of: "\t", with: "%09")
                .replacingOccurrences(of: "\n", with: "%0A").replacingOccurrences(of: "\r", with: "%0D")
        }

        /// %XX back to its byte wherever it is one; anything else as it is; bytes that aren't UTF-8 replaced.
        static func unescape(_ s: String) -> String {
            let b = Array(s.utf8)
            var out: [UInt8] = []
            var i = 0
            func hex(_ c: UInt8) -> UInt8? {
                switch c { case 0x30...0x39: return c - 0x30; case 0x41...0x46: return c - 0x37; case 0x61...0x66: return c - 0x57; default: return nil }
            }
            while i < b.count {
                if b[i] == 0x25, i + 2 < b.count, let h = hex(b[i + 1]), let l = hex(b[i + 2]) { out.append(h << 4 | l); i += 3 }
                else { out.append(b[i]); i += 1 }
            }
            return String(decoding: out, as: UTF8.self)
        }
    }

    /// A session waiting: one row per session, the reason its latest.
    public struct Row: Equatable, Identifiable, Sendable {
        public var session: String
        public var reason: Reason
        /// When Claude Code told the hooks (about 6 s after the ask, for a permission or a question).
        public var since: Date
        /// The session's folder, as the event gave it (may be cut at the front, starting with …, when very long).
        public var cwd: String
        public var pid: Int32?
        /// A person is attached to the session (nil: not said).
        public var attended: Bool?
        /// Where the session runs, as Claude Code's status file names it (`entrypoint`: `cli`, `claude-desktop`, …); nil
        /// when it says nothing. Filled by `Board` from the look it already makes; the reducer leaves it alone.
        public var entrypoint: String?

        public init(session: String, reason: Reason, since: Date, cwd: String = "", pid: Int32? = nil, attended: Bool? = nil,
                    entrypoint: String? = nil) {
            self.session = session; self.reason = reason; self.since = since; self.cwd = cwd; self.pid = pid; self.attended = attended
            self.entrypoint = entrypoint
        }

        /// The folder's last name, as a row shows it.
        public var folder: String {
            var p = cwd
            while p.count > 1 && p.hasSuffix("/") { p.removeLast() }
            if p == "/" { return p }
            return p.split(separator: "/").last.map(String.init) ?? p
        }

        /// The session and the reason: a new one of these is new to the person (a notification's de-dup key).
        public var id: String { session + " " + reason.rawValue }
    }

    // MARK: the reducer

    /// The rows the events add up to. Pure: the clock and Claude Code's status come in as parameters.
    public struct State: Equatable, Sendable {
        public private(set) var bySession: [String: Row] = [:]
        /// Each session's latest clearing event: an older event landing after it is old news.
        var cleared: [String: Date] = [:]

        public init() {}

        public mutating func apply<S: Sequence>(_ events: S) where S.Element == Event { for e in events { apply(e) } }

        public mutating func apply(_ e: Event) {
            if let c = cleared[e.session], e.time < c { return }
            switch e.kind {
            case .clear:
                cleared[e.session] = Swift.max(cleared[e.session] ?? e.time, e.time)
                if let r = bySession[e.session], r.since <= e.time { bySession[e.session] = nil }
            case .wait(let reason):
                if var r = bySession[e.session] {
                    if r.reason == reason {
                        // the same wait told again: waiting since the first word, what was missing filled in
                        r.since = Swift.min(r.since, e.time)
                        if r.pid == nil { r.pid = e.pid }
                        if r.cwd.isEmpty { r.cwd = e.cwd }
                        if r.attended == nil { r.attended = e.attended }
                        bySession[e.session] = r
                        return
                    }
                    if e.time < r.since { return }
                }
                bySession[e.session] = Row(session: e.session, reason: reason, since: e.time, cwd: e.cwd, pid: e.pid, attended: e.attended)
            }
        }

        /// The rows still waiting at `now`, the longest waiting first.
        public func rows(now: Date, look: (Row) -> Look) -> [Row] {
            bySession.values.filter { Waiting.keeps($0, now: now, look: look($0)) }
                .sorted { ($0.since, $0.session) < ($1.since, $1.session) }
        }

        /// `rows(now:look:)`, and what they drop forgotten.
        public mutating func settle(now: Date, look: (Row) -> Look) -> [Row] {
            let kept = rows(now: now, look: look)
            bySession = Dictionary(uniqueKeysWithValues: kept.map { ($0.session, $0) })
            cleared = cleared.filter { now.timeIntervalSince($0.value) < expiry }
            return kept
        }
    }

    /// A row stays while it is younger than `expiry`, its process is there, and Claude Code's status, written after the
    /// row began, doesn't say otherwise: another session in that process, busy (answered, or a new turn), or idle while
    /// it asked (the ask is gone). Without a status written since, the row stays.
    public static func keeps(_ r: Row, now: Date, look: Look) -> Bool {
        guard now.timeIntervalSince(r.since) < expiry, !look.gone else { return false }
        guard let f = look.file, let written = look.written, written > r.since else { return true }
        if let id = f.sessionId, id != r.session { return false }
        switch f.status {
        case .busy?: return false
        case .idle?: return !r.reason.needsYou
        default: return true
        }
    }

    // MARK: Claude Code's own status

    /// What Claude Code says about a row's process now.
    public struct Look: Equatable, Sendable {
        /// The process is gone, or its status file is (once it had one).
        public var gone: Bool
        public var file: SessionFile?
        /// When the status was last set: the file's `statusUpdatedAt`, else its modification time.
        public var written: Date?

        public init(gone: Bool = false, file: SessionFile? = nil, written: Date? = nil) {
            self.gone = gone; self.file = file; self.written = written
        }

        public static let unknown = Look()
    }

    /// Claude Code's `<folder>/sessions/<pid>.json`, read tolerantly: its fields aren't documented, so each is taken only
    /// when it has the expected kind, and anything else is ignored.
    public struct SessionFile: Equatable, Sendable {
        public enum Status: Equatable, Sendable { case busy, shell, idle, waiting, other(String) }

        public var sessionId: String?
        public var status: Status?
        public var waitingFor: String?
        /// When the status last changed (`statusUpdatedAt`, ms since 1970): the file is written for other reasons too.
        public var updatedAt: Date?
        /// Where the session runs (`cli`, `claude-desktop`, …), as written.
        public var entrypoint: String?

        public init(sessionId: String? = nil, status: Status? = nil, waitingFor: String? = nil, updatedAt: Date? = nil,
                    entrypoint: String? = nil) {
            self.sessionId = sessionId; self.status = status; self.waitingFor = waitingFor; self.updatedAt = updatedAt
            self.entrypoint = entrypoint
        }

        /// nil: not a JSON object.
        public static func decode(_ data: Data) -> SessionFile? {
            guard let o = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else { return nil }
            var f = SessionFile(sessionId: o["sessionId"] as? String, waitingFor: o["waitingFor"] as? String,
                                entrypoint: o["entrypoint"] as? String)
            if let n = o["statusUpdatedAt"] as? NSNumber, CFGetTypeID(n) != CFBooleanGetTypeID(), n.doubleValue.isFinite, n.doubleValue > 0 {
                f.updatedAt = Date(timeIntervalSince1970: n.doubleValue / 1000)
            }
            if let s = (o["status"] as? String)?.lowercased() {
                switch s {
                case "busy": f.status = .busy
                case "shell": f.status = .shell
                case "idle": f.status = .idle
                case "waiting": f.status = .waiting
                default: f.status = .other(s)
                }
            }
            return f
        }

        /// The most read of one.
        public static let max = 64 << 10
    }

    /// A process is there (signal 0: no signal is sent; EPERM means there, another user's).
    @Sendable public static func isAlive(_ pid: Int32) -> Bool {
        guard pid > 0 else { return false }
        return kill(pid, 0) == 0 || errno == EPERM
    }

    /// The looks for one Claude Code folder: the process, then its status file.
    public final class Sessions {
        /// The Claude Code folder (the default one's is ~/.claude).
        public let folder: String
        let alive: (Int32) -> Bool
        /// The pids whose status file was seen: its going away then means the session ended.
        var seen = Set<Int32>()
        /// The pids the kernel said have ended (`BoardWatch`): one not reaped yet still answers a signal.
        private var over = Set<Int32>()

        public init(folder: AuthFolder, alive: @escaping (Int32) -> Bool = Waiting.isAlive) {
            self.folder = folder.path; self.alive = alive
        }

        public init(path: String, alive: @escaping (Int32) -> Bool = Waiting.isAlive) {
            folder = path; self.alive = alive
        }

        public func look(_ row: Row) -> Look {
            guard let pid = row.pid else { return .unknown }
            guard !over.contains(pid), alive(pid) else { seen.remove(pid); return Look(gone: true) }
            let path = (folder as NSString).appendingPathComponent("sessions/\(pid).json")
            switch Self.read(path) {
            case .missing: return seen.contains(pid) ? Look(gone: true) : .unknown
            case .unreadable: return .unknown
            case .read(let data, let modified):
                seen.insert(pid)
                let file = SessionFile.decode(data)
                // when the status changed, as the file says; its modification time only when it doesn't say
                return Look(file: file, written: file?.updatedAt ?? modified)
            }
        }

        /// The process has ended: its rows are gone at the next look.
        func ended(_ pid: Int32) { over.insert(pid) }

        /// Forget the pids no row has any more.
        public func keep(pids: [Int32]) { seen.formIntersection(pids); over.formIntersection(pids) }

        enum Read { case missing, unreadable, read(Data, Date) }

        /// A regular file, never through a link, at most `SessionFile.max`, with its modification time.
        static func read(_ path: String) -> Read {
            let fd = open(path, O_RDONLY | O_NONBLOCK | O_NOFOLLOW)
            guard fd >= 0 else { return errno == ENOENT ? .missing : .unreadable }
            let h = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
            var st = stat()
            guard fstat(fd, &st) == 0, (st.st_mode & S_IFMT) == S_IFREG, st.st_size <= off_t(SessionFile.max),
                  let data = try? h.read(upToCount: SessionFile.max + 1), data.count <= SessionFile.max else { return .unreadable }
            let t = Date(timeIntervalSince1970: Double(st.st_mtimespec.tv_sec) + Double(st.st_mtimespec.tv_nsec) / 1e9)
            return .read(data, t)
        }
    }

    // MARK: the log

    /// One profile's log, read from where the last read stopped. Its reader owns it: past `rotateAt` it is renamed to
    /// `<log>.1` (the previous one replaced) and read to its end once more; a new one is begun by the next event. The
    /// first read takes `<log>.1` too, so a launch sees the last hour across a rotation.
    public final class Log {
        public let path: String
        public let rotateAt: Int
        var handle: FileHandle?
        var inode: UInt64 = 0
        var partial: [UInt8] = []
        var started = false

        public init(path: String, rotateAt: Int = 512 << 10) { self.path = path; self.rotateAt = rotateAt }

        /// The events written since the last read, in the order they were written.
        public func read() -> [Event] {
            var out: [Event] = []
            if !started {
                started = true
                if let old = Self.open(path + ".1") { out += Self.lines(Self.tail(old.handle, size: old.size, max: rotateAt * 2), partial: &partial) }
                partial = []
            }
            for _ in 0..<2 {
                if handle == nil {
                    guard let opened = Self.open(path) else { return out }
                    handle = opened.handle; inode = opened.inode; partial = []
                    out += Self.lines(Self.tail(opened.handle, size: opened.size, max: rotateAt * 2), partial: &partial)
                } else {
                    out += Self.lines(Self.rest(handle!), partial: &partial)
                }
                var l = stat()
                let replaced = lstat(path, &l) != 0 || UInt64(l.st_ino) != inode
                if replaced {
                    // moved away or replaced by someone else: this one is read to its end; the new one next
                    handle = nil
                    continue
                }
                var st = stat()
                if let h = handle, fstat(h.fileDescriptor, &st) == 0, st.st_size >= off_t(rotateAt) {
                    let old = path + ".1"
                    unlink(old)
                    if rename(path, old) == 0 {
                        // a line appended as it was renamed is in the old one: read it to its end
                        out += Self.lines(Self.rest(h), partial: &partial)
                        handle = nil; partial = []
                    }
                }
                break
            }
            return out
        }

        static func open(_ path: String) -> (handle: FileHandle, size: Int, inode: UInt64)? {
            let fd = Darwin.open(path, O_RDONLY | O_NONBLOCK | O_NOFOLLOW)
            guard fd >= 0 else { return nil }
            let h = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
            var st = stat()
            guard fstat(fd, &st) == 0, (st.st_mode & S_IFMT) == S_IFREG else { return nil }
            return (h, Int(st.st_size), UInt64(st.st_ino))
        }

        /// From the start, or the last `max` bytes from a line's start when it is larger.
        static func tail(_ h: FileHandle, size: Int, max: Int) -> [UInt8] {
            guard size > max else { return rest(h) }
            guard (try? h.seek(toOffset: UInt64(size - max))) != nil else { return [] }
            let b = rest(h)
            guard let nl = b.firstIndex(of: 0x0A) else { return [] }
            return Array(b[(nl + 1)...])
        }

        /// What is left to read, at most 8 MB at a time.
        static func rest(_ h: FileHandle) -> [UInt8] {
            (try? h.read(upToCount: 8 << 20)).map { Array($0) } ?? []
        }

        /// Whole lines parsed; a last piece without its newline kept in `partial` (never more than a line's worth).
        static func lines(_ bytes: [UInt8], partial: inout [UInt8]) -> [Event] {
            guard !bytes.isEmpty else { return [] }
            let all = partial + bytes
            var out: [Event] = []
            var start = 0
            for (i, c) in all.enumerated() where c == 0x0A {
                if let s = String(bytes: all[start..<i], encoding: .utf8), let e = Event.parse(s) { out.append(e) }
                start = i + 1
            }
            partial = all.count - start < Event.maxLine ? Array(all[start...]) : []
            return out
        }
    }

    // MARK: one profile's board

    /// One profile's rows: its log and its Claude Code folder's status files, with an injected clock. One caller at a
    /// time (the app's own queue). `BoardWatch` looks at one whenever something about it changes.
    public final class Board {
        public let log: Log
        public let sessions: Sessions
        let now: () -> Date
        var state = State()
        var first = true
        public private(set) var rows: [Row] = []

        public struct Update: Equatable, Sendable {
            /// Every row waiting, the longest first.
            public let rows: [Row]
            /// The rows whose id is new since the last refresh (on the first one, only those younger than `launchWindow`):
            /// the ones to tell the person about.
            public let arrived: [Row]
        }

        public init(log: String, folder: AuthFolder, now: @escaping () -> Date = Date.init,
                    alive: @escaping (Int32) -> Bool = Waiting.isAlive, rotateAt: Int = 512 << 10) {
            self.log = Log(path: log, rotateAt: rotateAt)
            sessions = Sessions(folder: folder, alive: alive)
            self.now = now
        }

        public func refresh() -> Update {
            state.apply(log.read())
            let t = now()
            // each row's look once: it decides the row, and names where the session runs
            var looks: [String: Look] = [:]
            var kept = state.settle(now: t, look: { r in let l = sessions.look(r); looks[r.session] = l; return l })
            for i in kept.indices { kept[i].entrypoint = looks[kept[i].session]?.file?.entrypoint }
            // the same id since the same time: already told (asked again between two refreshes is a new time)
            func told(_ r: Row) -> String { "\(r.id) \(r.since.timeIntervalSince1970)" }
            let had = Set(rows.map(told))
            var arrived = kept.filter { !had.contains(told($0)) }
            if first { arrived = arrived.filter { t.timeIntervalSince($0.since) < Waiting.launchWindow }; first = false }
            rows = kept
            sessions.keep(pids: kept.compactMap(\.pid))
            tidyMarks(t)
            return Update(rows: kept, arrived: arrived)
        }

        var tidied: Date?

        /// The helper's pending marks of sessions that left no word (a crash) go after `expiry`; once a minute at most.
        func tidyMarks(_ t: Date) {
            if let tidied, t.timeIntervalSince(tidied) < 60 { return }
            tidied = t
            let dir = Waiting.pending(log.path), fm = FileManager.default
            for name in (try? fm.contentsOfDirectory(atPath: dir)) ?? [] where !rows.contains(where: { $0.session == name }) {
                let p = (dir as NSString).appendingPathComponent(name)
                var st = stat()
                guard lstat(p, &st) == 0, (st.st_mode & S_IFMT) == S_IFREG,
                      t.timeIntervalSince1970 - Double(st.st_mtimespec.tv_sec) >= Waiting.expiry else { continue }
                unlink(p)
            }
        }
    }
}
