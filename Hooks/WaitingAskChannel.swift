// ClaudeHooks · Waiting on you, "ask": the app's side of the channel the helper (WaitingAsk.swift) speaks through. Foundation
// only, no views: value types an app's UI draws, a listener that says "somebody is here" and reads what is asked, and the
// one call that answers.
//
// The ask folder is the app's own, owner only (0700), made by `Listener.start` (a link or a file in the way of any of its
// parts is replaced by a real folder), and everything in it is owner only (0600):
//   heartbeat   the listener's pid and a modification time it renews every `Listener.beat` seconds, from the main queue.
//               "Listening" is that file fresh (`Ask.fresh`, 10 s) and its pid alive: a quit app takes it away; a crashed
//               or hung one stops renewing it, and the helper stops asking within seconds, so a button never waits for nobody.
//   req/<id>    one request, written whole by the helper (header line, then the hook's JSON), removed when it ends.
//   ans/<id>    the answer, `allow <digest>` or `deny <digest>` for a permission (`answer(id:_:)`), or `answer <digest>` and one
//               base64 line per question for a question (`answer(id:answers:)`), put there by the listener, the first one
//               only. The digest is the SHA-256 (hex) of `req/<id>` as this listener read it: the helper keeps the one of
//               the file it published and prints a decision only for a match, so an answer is for what the app showed.
//   end/<id>    a word the helper leaves when a request ends (`End`): read once by `poll()` and taken away.
// The helper never reads a file here it didn't verify: a plain file, this user's, no link, a small one.
//
// What an answer does: `allow` or `deny` printed by the helper as Claude Code's decision, or, for a question, `allow` with
// the questions' answers. A request that ended any other way (the person answered in the terminal, the session went, the
// helper's cap ran out) is reported as `End`, and its answer, if one comes late, is never delivered. Never logged or posted
// from here; a request's tool input is in memory and in `req/<id>` only while it is pending.
//
// A question (AskUserQuestion) is listed only for a listener that asks for it (`Listener(includesQuestions: true)`): by
// default `poll()` and `Update` hold permission requests only, as before the helper asked questions, so a caller that
// doesn't show them never sees one, and the helper never asks one of it: the opt-in is a stamp file, `questions` (the
// heartbeat's pid, renewed with it), that only a started listener that includes questions writes, and the helper's old early
// exit for AskUserQuestion stays unless that stamp is fresh and names the heartbeat's own pid. `stop()` takes it away, a
// started listener that doesn't include questions takes it away, and one left behind (a crash, a hang) is dead within
// `Waiting.Ask.fresh` seconds. `Request.parse` is a parser of one file and reads a question like any request.

import CryptoKit
import Foundation
import Runs
import SafeFS
import os

extension Waiting.Ask {
    /// What the person chose.
    public enum Decision: String, Equatable, Sendable { case allow, deny }

    /// How a request ended.
    public enum End: String, Equatable, CaseIterable, Sendable {
        /// An answer was delivered to Claude Code (allow or deny, whichever it was).
        case answered
        /// The person answered in the terminal (or the session went on by itself): the buttons are useless.
        case elsewhere
        /// The session ended, the app stopped beating, or the helper went without a word.
        case gone
        /// The helper's cap ran out: Claude Code's own dialog stays.
        case timedOut = "timeout"
        /// An answer came that wasn't `allow` or `deny`: nothing was delivered, Claude Code's own dialog stays.
        case ignored
    }

    /// One request, as the helper wrote it.
    public struct Request: Equatable, Identifiable, Sendable {
        public var id: String
        public var session: String
        /// The session's folder, as Claude Code gave it.
        public var cwd: String
        public var tool: String
        /// The tool's input, whole, as compact JSON text (keys sorted). Never logged.
        public var toolInput: String
        public var permissionMode: String?
        public var transcript: String?
        /// The `claude` process the session runs in, and the terminal it is on (`ttys003`; nil: none).
        public var claudePid: Int32
        public var tty: String?
        /// The helper's own pid: while it lives, an answer can still be delivered.
        public var helperPid: Int32
        public var time: Date
        /// The most the helper waits, in seconds; 0: no deadline.
        public var cap: Int
        /// The SHA-256, in lowercase hex, of the request file as it was read: what an answer is bound to.
        public var digest: String

        public init(id: String, session: String, cwd: String = "", tool: String, toolInput: String = "{}", permissionMode: String? = nil,
                    transcript: String? = nil, claudePid: Int32, tty: String? = nil, helperPid: Int32, time: Date, cap: Int = Waiting.Ask.defaultCap,
                    digest: String = "") {
            self.id = id; self.session = session; self.cwd = cwd; self.tool = tool; self.toolInput = toolInput
            self.permissionMode = permissionMode; self.transcript = transcript; self.claudePid = claudePid; self.tty = tty
            self.helperPid = helperPid; self.time = time; self.cap = cap; self.digest = digest
        }

        /// The SHA-256 of some bytes, lowercase hex (what the helper's `shasum -a 256` prints).
        public static func sha256(_ data: Data) -> String {
            SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
        }

        /// When the helper stops waiting; `Date.distantFuture` for a request with no deadline (`cap` 0).
        public var expires: Date { hasDeadline ? time.addingTimeInterval(TimeInterval(cap)) : .distantFuture }

        /// False for a request with no deadline (`cap` 0): the app shows none and it ends by its signals.
        public var hasDeadline: Bool { cap != Waiting.Ask.noDeadline }

        /// When the listener stops trusting a helper pid that still looks alive: `staleGrace` s past `expires`, and for a
        /// request with no deadline past the helper's own last-resort limit (the entry's `timeout`, 3600 s) instead, so a
        /// request file left by a killed helper whose pid was reused is never an answerable phantom for long.
        public var staleAfter: Date {
            time.addingTimeInterval(TimeInterval((hasDeadline ? cap : Waiting.Ask.noDeadlineTimeout) + Waiting.Ask.staleGrace))
        }

        /// The folder's last name, as a row shows it.
        public var folder: String {
            var p = cwd
            while p.count > 1 && p.hasSuffix("/") { p.removeLast() }
            if p == "/" { return p }
            return p.split(separator: "/").last.map(String.init) ?? p
        }

        /// The tool's input as an object (for a row's detail line); nil when it isn't one.
        public var toolInputObject: [String: Any]? {
            (try? JSONSerialization.jsonObject(with: Data(toolInput.utf8))) as? [String: Any]
        }

        /// The tool that asks a question (`tool`).
        public static let questionTool = "AskUserQuestion"

        /// A question put to the person (the AskUserQuestion tool), not a permission: it is answered with
        /// `Listener.answer(id:answers:)`, never with allow or deny.
        public var isQuestion: Bool { tool == Self.questionTool }

        /// One question of an AskUserQuestion, as the session shows it.
        public struct Question: Equatable, Sendable {
            public struct Option: Equatable, Sendable {
                public var label: String
                public var description: String
                public init(label: String, description: String = "") { self.label = label; self.description = description }

                /// What to draw for the label and the description: the text made safe (`Display`: control, bidi, invisible
                /// and format characters shown as `⟦U+XXXX⟧`, a line break counted not hidden). An app shows these, never
                /// `label` or `description` as they came; the answer itself is still the label as it came.
                public var displayLabel: Display { Display.make(label) }
                public var displayDescription: Display { Display.make(description) }
            }
            /// The question's text: the key of its answer.
            public var text: String
            /// The short tag the session shows over it (may be empty).
            public var header: String
            public var options: [Option]
            /// Several options may be chosen.
            public var multiSelect: Bool

            public init(text: String, header: String = "", options: [Option], multiSelect: Bool = false) {
                self.text = text; self.header = header; self.options = options; self.multiSelect = multiSelect
            }

            /// The question's text and its header as an app draws them: made safe by `Display`, so a bidi or invisible
            /// character in what the model wrote can't change what the person reads. `text` and `header` as they came are
            /// never drawn.
            public var displayText: Display { Display.make(text) }
            public var displayHeader: Display { Display.make(header) }

            /// The answer for these chosen options (by label): the label, or the labels joined with ", " in the order of
            /// the options shown. nil when none is chosen, a label isn't one of the options, a label repeats (in the
            /// choice or among the options), or a question that isn't `multiSelect` gets more than one.
            public func answer(choosing labels: [String]) -> String? {
                let known = options.map(\.label)
                guard !labels.isEmpty, Set(labels).count == labels.count, Set(known).count == known.count, labels.allSatisfy(known.contains),
                      multiSelect || labels.count == 1 else { return nil }
                let joined = known.filter(labels.contains).joined(separator: ", ")
                return Waiting.Ask.validAnswer(joined) ? joined : nil
            }

            /// The answer for a typed text: the text itself, when the helper would take it (`Waiting.Ask.validAnswer`).
            public func answer(typed: String) -> String? { Waiting.Ask.validAnswer(typed) ? typed : nil }
        }

        /// The questions of an AskUserQuestion, in the order the answer lines follow. nil: not a question, or one that
        /// can't be answered (no questions or more than `Waiting.Ask.maxQuestions`, a question with no text or a text another
        /// question has, an option with no label or a label another option of it has).
        public var questions: [Question]? {
            guard isQuestion, let raw = toolInputObject?["questions"] as? [[String: Any]],
                  (1...Waiting.Ask.maxQuestions).contains(raw.count) else { return nil }
            var out: [Question] = []
            for q in raw {
                guard let text = q["question"] as? String, !text.isEmpty, !out.contains(where: { $0.text == text }) else { return nil }
                var options: [Question.Option] = []
                for o in (q["options"] as? [[String: Any]]) ?? [] {
                    guard let label = o["label"] as? String, !label.isEmpty, !options.contains(where: { $0.label == label }) else { return nil }
                    options.append(.init(label: label, description: o["description"] as? String ?? ""))
                }
                out.append(Question(text: text, header: q["header"] as? String ?? "", options: options,
                                    multiSelect: (q["multiSelect"] as? Bool) ?? false))
            }
            return out
        }

        /// The most a request file holds (the helper takes at most `Waiting.Ask.maxInput` of input).
        public static let maxFile = Waiting.Ask.maxInput + (16 << 10)

        /// The file's text: a header line (`a1`, id, time in ms, the helper's pid, claude's pid, its tty, the cap, tab-
        /// separated; the cap exactly as plain digits, 0 to 900, never signed, padded or spelled another way, and 0 means
        /// no deadline), then the hook's JSON as it came. nil: not such a request (wrong shape, an event that isn't
        /// PermissionRequest, a session id or tool name that isn't plain, a tool input that isn't an object).
        public static func parse(_ data: Data) -> Request? {
            guard data.count <= maxFile, let nl = data.firstIndex(of: 0x0A),
                  let header = String(data: data[data.startIndex..<nl], encoding: .utf8) else { return nil }
            let f = header.split(separator: "\t", omittingEmptySubsequences: false).map(String.init)
            guard f.count == 7, f[0] == "a1", Listener.validID(f[1]), let ms = Int64(f[2]), ms > 0,
                  let helper = Int32(f[3]), helper > 0, let claude = Int32(f[4]), claude > 0, let cap = Int(f[6]), String(cap) == f[6], (0...900).contains(cap),
                  f[5].count <= 32, f[5].unicodeScalars.allSatisfy({ $0.isASCII && (CharacterSet.alphanumerics.contains($0) || $0 == "/") })
            else { return nil }
            guard let o = (try? JSONSerialization.jsonObject(with: data[data.index(after: nl)...])) as? [String: Any],
                  o["hook_event_name"] as? String == "PermissionRequest",
                  let session = o["session_id"] as? String, (1...64).contains(session.count),
                  session.unicodeScalars.allSatisfy({ CharacterSet.alphanumerics.contains($0) && $0.isASCII || $0 == "-" || $0 == "_" }),
                  let tool = o["tool_name"] as? String, (1...200).contains(tool.count),
                  tool.unicodeScalars.allSatisfy({ $0.value >= 0x20 && $0.value != 0x7F })
            else { return nil }
            var input = "{}"
            if let raw = o["tool_input"] {
                guard let dict = raw as? [String: Any],
                      let d = try? JSONSerialization.data(withJSONObject: dict, options: [.sortedKeys, .withoutEscapingSlashes]) else { return nil }
                input = String(decoding: d, as: UTF8.self)
            }
            return Request(id: f[1], session: session, cwd: o["cwd"] as? String ?? "", tool: tool, toolInput: input,
                           permissionMode: o["permission_mode"] as? String, transcript: o["transcript_path"] as? String,
                           claudePid: claude, tty: f[5].isEmpty ? nil : f[5], helperPid: helper,
                           time: Date(timeIntervalSince1970: Double(ms) / 1000), cap: cap, digest: sha256(data))
        }
    }

    /// A request that ended, and how.
    public struct Ended: Equatable, Sendable {
        public var id: String
        public var end: End
    }

    /// What one look at the folder found.
    public struct Update: Equatable, Sendable {
        /// The requests still waiting for an answer, the oldest first.
        public var requests: [Request]
        /// The ones that ended since the last look, once each.
        public var ended: [Ended]
    }

    /// The app side: the heartbeat, the requests, the answers. One per ask folder, owned by the app that installed the
    /// entry; thread-safe: every property that changes is read and changed with `lock` held only (what its `@unchecked
    /// Sendable` rests on), and its looks run on a queue of its own.
    public final class Listener: @unchecked Sendable {
        /// Seconds between two renewals of the heartbeat.
        public static let beat: TimeInterval = 3
        /// Seconds between two looks that nothing asked for (a disk that sends no events, a request past its time).
        public static let sweep: TimeInterval = 30

        public let folder: String
        let alive: @Sendable (Int32) -> Bool
        let now: @Sendable () -> Date
        let lock = OSAllocatedUnfairLock()
        var known: [String: Request] = [:]
        /// The helpers the kernel said have ended: one its parent hasn't reaped yet still answers a signal.
        var over = Set<Int32>()
        private var files: FileWatch?
        private var helpers: ExitWatch?
        /// Whether `poll()` lists questions (AskUserQuestion) too. Off by default: an existing caller sees permissions only.
        public let includesQuestions: Bool
        /// Questions this listener found and doesn't list (`includesQuestions` off): left in place for the helper, never
        /// shown, never answered, their end marks taken without a word.
        var hidden: [String: Request] = [:]
        var timer: DispatchSourceTimer?
        var last: Update?
        var lastBeat: Date?
        /// Set by `stop()` under the lock: nothing beats after it, whatever was already queued.
        var stopped = true
        /// A renewal is queued on `beatQueue` and hasn't run (a hung queue gets one, not one a beat).
        var beatQueued = false

        /// `includesQuestions`: list a question (AskUserQuestion) as a request, to be answered with `answer(id:answers:)`.
        /// Leave it off (the default) to see permission requests only, exactly what a listener saw before questions were
        /// asked. It is also what the helper goes by: `start` writes the `questions` stamp only for a listener that includes
        /// them (see `questionsStamp`), and without it the helper leaves a question to Claude Code's own dialog, as before.
        @preconcurrency
        public init(folder: String, includesQuestions: Bool = false, alive: @escaping @Sendable (Int32) -> Bool = Waiting.isAlive,
                    now: @escaping @Sendable () -> Date = { Date() }) {
            self.folder = folder; self.includesQuestions = includesQuestions; self.alive = alive; self.now = now
        }

        deinit { stop() }

        var heartbeat: String { folder + "/heartbeat" }
        /// The stamp that says "this app takes questions" (`includesQuestions`): the heartbeat's pid, renewed with it. The
        /// helper asks a question only while it is fresh and names the heartbeat's own pid; a listener that doesn't include
        /// questions takes it away when it starts, and every listener when it stops, so a stale stamp (a crash, a hang)
        /// is dead within `Waiting.Ask.fresh` seconds and a question is never asked of an app that won't show it.
        var questionsStamp: String { folder + "/questions" }
        var requestsDir: String { folder + "/req" }
        var answersDir: String { folder + "/ans" }
        var endsDir: String { folder + "/end" }

        /// An id the helper makes: letters, digits and dashes, 1 to 64.
        static func validID(_ s: String) -> Bool {
            (1...64).contains(s.utf8.count) && s.utf8.allSatisfy { ($0 >= 0x30 && $0 <= 0x39) || ($0 >= 0x41 && $0 <= 0x5A) || ($0 >= 0x61 && $0 <= 0x7A) || $0 == 0x2D }
        }

        // MARK: listening

        /// The folder and its three made owner only (anything else in the way of one is replaced), the heartbeat begun and
        /// renewed every `beat` seconds, and the folder watched: a request or an end mark that comes, or a helper that ends, is
        /// looked at as it happens (the kernel's word: FileWatch, ExitWatch), and every `every` seconds whatever happened.
        /// `onChange` is told (on `queue`) whenever the requests changed or one ended. False when the folder couldn't be made or
        /// the heartbeat couldn't be written; nothing then listens.
        ///
        /// The heartbeat is renewed on `beatQueue`, the main queue by default, on purpose: it says "this app can show the
        /// buttons right now", and an app whose main thread hangs can't. Renewed from the timer's own queue it would go
        /// on beating for a frozen window, and the helper would ask for answers nobody can give; renewed from the main
        /// queue it goes stale within `Waiting.Ask.fresh` seconds and the helper stops asking. Pass another queue only where
        /// there is no main run loop (a command-line tool, a check).
        @preconcurrency @discardableResult
        public func start(every: TimeInterval = Listener.sweep, queue: DispatchQueue = .main, beatQueue: DispatchQueue = .main,
                          onChange: @escaping @Sendable (Update) -> Void) -> Bool {
            stop()
            guard prepare() else { return false }
            // a listener that doesn't take questions leaves no "takes questions" stamp behind, whoever wrote it
            if !includesQuestions { unlink(questionsStamp) }
            lock.lock(); stopped = false; lock.unlock()
            guard beat(force: true) else { lock.lock(); stopped = true; lock.unlock(); return false }
            let looks = DispatchQueue(label: "cl_kit.hooks.ask")
            let look: @Sendable () -> Void = { [weak self] in self?.look(tell: { u in queue.async { onChange(u) } }) }
            let t = DispatchSource.makeTimerSource(queue: looks)
            t.schedule(deadline: .now() + Self.beat, repeating: Self.beat, leeway: .milliseconds(250))
            t.setEventHandler { [weak self] in self?.queueBeat(on: beatQueue) }
            let f = FileWatch([requestsDir, endsDir], queue: looks, sweep: every, onChange: look)
            let h = ExitWatch(queue: looks) { [weak self] pid in
                guard let self else { return }
                self.lock.lock(); self.over.insert(pid); self.lock.unlock()
                look()
            }
            lock.lock()
            let still = !stopped
            if still { timer = t; files = f; helpers = h; last = nil }
            lock.unlock()
            t.resume()
            // (stopped from another thread meanwhile: nothing is left running)
            guard still else { t.cancel(); f.stop(); h.stop(); return false }
            looks.async(execute: look)
            return true
        }

        /// One look on the listener's own queue: told when something changed, and the helpers now waited on watched.
        private func look(tell: (Update) -> Void) {
            let u = poll()
            lock.lock()
            let changed = !stopped && (u != last || !u.ended.isEmpty)
            last = u
            let pids = Set(known.values.map(\.helperPid)).union(hidden.values.map(\.helperPid)), h = helpers
            over.formIntersection(pids)
            lock.unlock()
            h?.watch(pids)
            if changed { tell(u) }
        }

        /// Stops the timer and the watches and takes the heartbeat away (only if it is this process's): nobody listens from
        /// here on.
        public func stop() {
            // under the lock, the same one a renewal takes: a renewal already queued finds `stopped` and does nothing, so
            // it can't write the heartbeat again after this has taken it away
            lock.lock(); defer { lock.unlock() }
            stopped = true
            timer?.cancel(); timer = nil
            files?.stop(); files = nil
            helpers?.stop(); helpers = nil
            for p in [heartbeat, questionsStamp] {
                if let d = Waiting.Ask.read(p, max: 16), String(decoding: d, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines) == String(getpid()) {
                    unlink(p)
                }
            }
        }

        /// The folder and its `req`, `ans` and `end`, owner only.
        public func prepare() -> Bool {
            try? FileManager.default.createDirectory(atPath: (folder as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
            return [folder, requestsDir, answersDir, endsDir].allSatisfy(Waiting.Ask.ensureDir)
        }

        /// Asks `queue` to renew the heartbeat when it is due (once at a time, never after `stop()`).
        func queueBeat(on queue: DispatchQueue) {
            lock.lock()
            let t = now()
            if stopped || beatQueued { lock.unlock(); return }
            // (half a beat: the timer that asks comes a little early now and then, and a beat skipped for that would double the gap)
            if let l = lastBeat, t.timeIntervalSince(l) < Self.beat / 2, t >= l { lock.unlock(); return }
            beatQueued = true
            lock.unlock()
            queue.async { [weak self] in
                guard let self else { return }
                self.lock.lock(); self.beatQueued = false; self.lock.unlock()
                _ = self.beat(force: false)
            }
        }

        /// Renews the heartbeat: its time touched, or the file written new (its pid, owner only, through a temp file and a
        /// rename) when it isn't there, isn't this user's plain file, or `force`. Nothing once `stop()` has run; the lock is
        /// held throughout, so `stop()` unlinks either before it or after it, never between.
        /// A listener that includes questions renews its `questions` stamp the same way, in the same beat; when that can't
        /// be written the beat still counts (permissions go on) and the helper asks no question.
        func beat(force: Bool) -> Bool {
            lock.lock(); defer { lock.unlock() }
            guard !stopped else { return false }
            lastBeat = now()
            guard renew(heartbeat, force: force) else { return false }
            if includesQuestions { _ = renew(questionsStamp, force: force) }
            return true
        }

        /// One stamp (a file holding this pid, owner only) renewed: its time touched, or written new through a temp file and
        /// a rename when it isn't there, isn't this user's plain file, or `force`. The lock is held by the caller.
        private func renew(_ path: String, force: Bool) -> Bool {
            var st = stat()
            if !force, lstat(path, &st) == 0, (st.st_mode & S_IFMT) == S_IFREG, st.st_uid == geteuid(), utimes(path, nil) == 0 { return true }
            let tmp = folder + "/." + (path as NSString).lastPathComponent + ".\(getpid())"
            unlink(tmp)
            let fd = open(tmp, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW, 0o600)
            guard fd >= 0 else { return false }
            let body = Array("\(getpid())\n".utf8)
            let ok = fchmod(fd, 0o600) == 0 && Darwin.write(fd, body, body.count) == body.count
            close(fd)
            guard ok, rename(tmp, path) == 0 else { unlink(tmp); return false }
            return true
        }

        // MARK: looking

        /// One look at the folder: the end marks (read once, taken away), the requests (each file read once), the ones whose
        /// helper died without a word ended as `gone`, and the old leftovers swept. Safe to call whenever; a started listener
        /// does it by itself.
        public func poll() -> Update {
            lock.lock(); defer { lock.unlock() }
            let t = now()
            var ended: [Ended] = []
            var seen = Set<String>()
            // the requests first, then the ends: the helper writes its end before it takes its request away, so a request
            // missing here has its end below
            let names = Waiting.Ask.list(requestsDir)
            for (name, mtime) in Waiting.Ask.list(endsDir) {
                let p = endsDir + "/" + name
                guard Self.validID(name) else { if t.timeIntervalSince(mtime) > 60 { unlink(p) }; continue }
                let word = Waiting.Ask.read(p, max: 16).map { String(decoding: $0, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines) }
                // the mark read, it goes; so does whatever the helper left of its request (it removes those itself after its mark)
                unlink(p); unlink(requestsDir + "/" + name); unlink(answersDir + "/" + name)
                known[name] = nil
                seen.insert(name)
                // the end of a question this listener doesn't list is not told: it was never there for the caller
                if hidden.removeValue(forKey: name) != nil { continue }
                ended.append(Ended(id: name, end: word.flatMap(End.init(rawValue:)) ?? .gone))
            }
            for (name, mtime) in names {
                let p = requestsDir + "/" + name
                guard Self.validID(name) else { if t.timeIntervalSince(mtime) > 60 { unlink(p) }; continue }
                if known[name] != nil || hidden[name] != nil || seen.contains(name) { continue }
                if let data = Waiting.Ask.read(p, max: Request.maxFile), let r = Request.parse(data), r.id == name {
                    if r.isQuestion && !includesQuestions { hidden[name] = r } else { known[name] = r }
                }
                else if t.timeIntervalSince(mtime) > 60 { unlink(p) }
            }
            // an unlisted question whose helper is gone without its end mark, or past its time, is swept like a stale one
            let listed = Set(names.map(\.0))
            func isOver(_ r: Request) -> Bool { over.contains(r.helperPid) || !alive(r.helperPid) || t > r.staleAfter }
            for (id, r) in hidden where !listed.contains(id) || isOver(r) {
                var st = stat()
                if lstat(endsDir + "/" + id, &st) == 0 { continue }
                unlink(requestsDir + "/" + id); unlink(answersDir + "/" + id)
                hidden[id] = nil
            }
            // a request that was there and is gone with no word, or whose helper died or has run past its cap plus 30 s (one
            // with no deadline, cap 0: past the helper's last-resort limit plus 30 s, `Request.staleAfter`)
            for (id, r) in known {
                let vanished = !listed.contains(id)
                guard vanished || isOver(r) else { continue }
                // a helper ending now has its end mark (written first): the next look reads it
                var st = stat()
                if lstat(endsDir + "/" + id, &st) == 0 { continue }
                unlink(requestsDir + "/" + id); unlink(answersDir + "/" + id)
                known[id] = nil
                ended.append(Ended(id: id, end: .gone))
            }
            // answers nobody waits for any more
            for (name, mtime) in Waiting.Ask.list(answersDir) where known[name] == nil && t.timeIntervalSince(mtime) > 60 {
                unlink(answersDir + "/" + name)
            }
            let pending = known.values.sorted { ($0.time, $0.id) < ($1.time, $1.id) }
            return Update(requests: pending, ended: ended)
        }

        // MARK: answering

        /// Writes the answer for a request still waiting: the first one only (a second call, a request that ended, one
        /// the helper has gone from, one never seen by `poll()`, or a request file that changed since it was read is
        /// refused). False when it wasn't written. The answer is `allow <digest>` or `deny <digest>`, the digest being the
        /// request's (`Request.digest`, the SHA-256 of the file as read, checked again here against the file now): the
        /// helper prints Claude Code's decision only when it matches the request it published. Its end (`answered`) comes
        /// through `poll()`. A question (`Request.isQuestion`) is refused here: it takes `answer(id:answers:)`, and the
        /// helper would ignore an allow or deny for it.
        @discardableResult
        public func answer(id: String, _ decision: Decision) -> Bool {
            deliver(id: id) { r in r.isQuestion ? nil : decision.rawValue + " " + r.digest + "\n" }
        }

        /// Writes the answer for a question still waiting (the same rules as `answer(id:_:)`: the first one only, a request
        /// that ended or changed refused). `answers` is one answer for each of the request's `questions`, in that order
        /// (`Question.answer(choosing:)` or `answer(typed:)` make them); the call is refused, and nothing written, for a
        /// request that isn't a question or has no answerable `questions`, a count that differs, or an answer
        /// `Waiting.Ask.answerForm` refuses (empty, a control character, too long). The file is `answer <digest>` and a
        /// base64 line for each answer; the helper then prints Claude Code's allow with the questions' answers, keyed by
        /// the question texts of the request itself, and Claude goes on with them. It can't be taken back. Its end
        /// (`answered`) comes through `poll()`; `ignored` if the helper found the form malformed.
        @discardableResult
        public func answer(id: String, answers: [String]) -> Bool {
            deliver(id: id) { r in
                guard r.isQuestion, let qs = r.questions, qs.count == answers.count else { return nil }
                return Waiting.Ask.answerForm(digest: r.digest, answers: answers)
            }
        }

        /// The write of an answer file for a pending request: `form` gives its text from the request, nil to refuse.
        private func deliver(id: String, form: (Request) -> String?) -> Bool {
            guard Self.validID(id) else { return false }
            lock.lock(); defer { lock.unlock() }
            guard let r = known[id], alive(r.helperPid), r.digest.count == 64, let text = form(r) else { return false }
            var st = stat()
            guard lstat(requestsDir + "/" + id, &st) == 0, lstat(endsDir + "/" + id, &st) != 0,
                  let now = Waiting.Ask.read(requestsDir + "/" + id, max: Request.maxFile), Request.sha256(now) == r.digest else { return false }
            let tmp = answersDir + "/.a-\(id)-\(UUID().uuidString.prefix(8))"
            let body = Array(text.utf8)
            let fd = open(tmp, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW, 0o600)
            guard fd >= 0 else { return false }
            let ok = fchmod(fd, 0o600) == 0 && Darwin.write(fd, body, body.count) == body.count
            close(fd)
            // link, not rename: the first answer wins, and a later one finds the name taken
            let linked = ok && link(tmp, answersDir + "/" + id) == 0
            unlink(tmp)
            return linked
        }
    }

    // MARK: files

    /// A folder of the app's own, owner only: made, or made again when something else (a file, a link) is in its place.
    static func ensureDir(_ p: String) -> Bool {
        var st = stat()
        if lstat(p, &st) == 0 {
            if (st.st_mode & S_IFMT) == S_IFDIR { return st.st_uid == geteuid() && chmod(p, 0o700) == 0 }
            guard unlink(p) == 0 else { return false }
        }
        return mkdir(p, 0o700) == 0 && chmod(p, 0o700) == 0
    }

    /// The names in a folder (a dot-file among them) with their modification times.
    static func list(_ dir: String) -> [(String, Date)] {
        ((try? FileManager.default.contentsOfDirectory(atPath: dir)) ?? []).map { name in
            var st = stat()
            let m = lstat(dir + "/" + name, &st) == 0 ? Date(timeIntervalSince1970: Double(st.st_mtimespec.tv_sec)) : .distantPast
            return (name, m)
        }
    }

    /// A plain file of this user's, never through a link, at most `max` bytes; nil otherwise.
    static func read(_ path: String, max: Int) -> Data? {
        let fd = open(path, O_RDONLY | O_NONBLOCK | O_NOFOLLOW)
        guard fd >= 0 else { return nil }
        let h = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        var st = stat()
        guard fstat(fd, &st) == 0, (st.st_mode & S_IFMT) == S_IFREG, st.st_uid == geteuid(), st.st_size <= off_t(max),
              let data = try? h.read(upToCount: max + 1), data.count <= max else { return nil }
        return data
    }
}
