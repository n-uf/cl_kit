// Runs · the short ask: start `claude` on a folder, ask it who it is (its `initialize` answer's account) and, when an app
// wants more, its other read-only control requests (`also`: their subtypes, each answer handed back as it came, bounded),
// then stop it. No
// model message is ever sent, so nothing goes to a model; nothing is kept (no session, no tools, no MCP servers, no
// settings files, no slash commands). A timeout ends it whatever it does. The kit's part is the process and the answers as
// data; whose account they name is ClaudeAuth's, and what another request's answer means is the app's. A chat's own
// `claude` (a stream engine that sends messages) stays in the app.

import Foundation
import os

@available(*, deprecated, message: "Owned by agent-usage vNext")
public enum ClaudeAsk {
    /// `claude`'s arguments for the ask: stream-json in and out, nothing kept, nothing loaded, no tools.
    public static let arguments = ["-p", "--input-format", "stream-json", "--output-format", "stream-json", "--verbose",
                                   "--no-session-persistence", "--tools", "", "--strict-mcp-config", "--setting-sources", "",
                                   "--disable-slash-commands"]

    /// `initialize`'s request id. The requests in `also` follow it: "ask-2", "ask-3", … (`requestID(_:)`).
    public static let initializeID = "ask-1"
    /// The id of the `index`th request sent after `initialize` (from 0): the index into `also` once its repeats and any
    /// `initialize` in it are dropped (`also: ["a", "a", "b"]` sends "a" as ask-2 and "b" as ask-3). An app reads its
    /// answers by subtype (`Answer.replies`) and needs no id.
    public static func requestID(_ index: Int) -> String { "ask-\(index + 2)" }

    /// The longest output line read (bytes): a longer one is dropped whole, never parsed, and the lines after it are read.
    public static let lineMax = 1 << 20
    /// The largest reply kept for a request in `also` (its response object as JSON, bytes): a larger one is
    /// `.error("too large")`.
    public static let replyMax = 256 << 10

    /// The answer to one of the requests in `also`.
    public enum Reply: Equatable, Sendable {
        /// Its `response` object, as JSON with sorted keys (`{}` when it gave none, at most `replyMax`): the app reads it.
        case response(Data)
        /// An error answer, its text ("too large" for a reply over `replyMax`).
        case error(String)
    }

    /// How the ask ended.
    public enum End: Equatable, Sendable {
        /// Every answer asked for came (an error answer to a request in `also` counts: it said no).
        case answered
        /// The time ran out with an answer still missing (a complete answer read as it ended, after the stop, is
        /// `answered`; a part of one is kept in `Answer`).
        case timedOut
        /// `claude` ended before answering.
        case exited
        /// `claude` couldn't start (not there, the folder not there).
        case couldNotStart
    }

    /// How `claude` came to an end after the ask: by itself, once its input was closed, by SIGTERM, or by SIGKILL.
    public enum Stop: Equatable, Sendable {
        /// It ended before the ask stopped it (it had ended, or its output had and it ended within `grace`).
        case byItself
        /// It ended once its input was closed (the usual end: a stream-json `claude` ends at the end of its input).
        case inputClosed
        /// It ended on SIGTERM, `grace` after its input was closed.
        case terminated
        /// It was killed (SIGKILL), `grace` after SIGTERM.
        case killed
    }

    /// `initialize`'s answer, its named fields only: whether it named an account and a model list, as `claude` said them.
    public struct Initialize: Equatable, Sendable {
        /// The `account` object's `email` and `organization` (non-empty strings only); nil: no `account` object at all.
        public var account: [String: String]?
        /// The models' `value`s, in order; nil: no `models` list at all (an empty list is []).
        public var models: [String]?
        public init(account: [String: String]?, models: [String]?) { self.account = account; self.models = models }
    }

    public struct Answer: Equatable, Sendable {
        /// `initialize`'s `account`: `email` and `organization` (its name), each only when given and not empty; nil when
        /// no answer came. Empty when it names nobody (a key, a token). As a running claude's own word, for ClaudeAuth's
        /// `SignedInAccount.process`.
        public var account: [String: String]?
        /// The answers to the requests in `also` that came, by subtype.
        public var replies: [String: Reply]
        public var end: End
        /// `initialize`'s answer as it came (an account without a model list, models without an account); nil: none came.
        public var initialize: Initialize?
        /// How `claude` ended after the ask; nil when it couldn't start.
        public var stop: Stop?
        /// Its exit status, as the process ended: the status, or the signal's number when `signaled`; nil: not known.
        public var exitStatus: Int32?
        /// It ended by a signal (SIGTERM, SIGKILL, or its own crash).
        public var signaled: Bool
        public init(account: [String: String]? = nil, replies: [String: Reply] = [:], end: End,
                    initialize: Initialize? = nil, stop: Stop? = nil, exitStatus: Int32? = nil, signaled: Bool = false) {
            self.account = account; self.replies = replies; self.end = end
            self.initialize = initialize; self.stop = stop; self.exitStatus = exitStatus; self.signaled = signaled
        }
    }

    /// Asks `claude` once. `environment`: the run's (ClaudeEnvironment.make; the traceless pair is always added here);
    /// `folder`: where it runs, a folder (made by the caller: never made here). `also`: other control requests to send after
    /// `initialize`, by subtype (each once; `initialize` itself is always sent). Only requests that read (`get_usage` and the
    /// like): the ask is for asking, never for one that changes anything (`interrupt`, `set_model`, a permission answer).
    /// Ends on every answer asked for, on `claude`'s end, or
    /// after `timeout`; then `claude` is stopped step by step, each step `grace` after the last one: its input closed, then
    /// SIGTERM, then SIGKILL (`Answer.stop` says which step ended it, `exitStatus` how). SIGTERM comes only a grace after
    /// the input closed. After a timeout, once it is stopped, it waits up to one more grace for the output to end, so a line
    /// it wrote as it ended is read: every answer asked for there makes the end `answered`, else it is `timedOut`. Blocks
    /// up to `timeout` + 3 × `grace` + 2 s in the worst case (the input closed, SIGTERM, the kill's end waited for 2 s, the
    /// output's end waited for): off the main thread.
    public static func ask(claude: String, environment: [String: String], folder: String, also: [String] = [],
                           timeout: TimeInterval = 25, grace: TimeInterval = 1.5) -> Answer {
        var subtypes: [String] = []
        for s in also where s != "initialize" && !subtypes.contains(s) { subtypes.append(s) }
        var isFolder: ObjCBool = false
        guard FileManager.default.fileExists(atPath: folder, isDirectory: &isFolder), isFolder.boolValue else { return Answer(end: .couldNotStart) }
        // always traceless, whatever the caller passed: the ask never leaves a marker or a memory folder in the profile's folder
        var env = environment
        for (k, v) in ClaudeEnvironment.traceless { env[k] = v }
        let run = RunningProgram(Program(claude, arguments, environment: env, folder: .at(folder), timeout: .infinity))
        let state = Collected(requests: subtypes)
        let done = DispatchSemaphore(value: 0), ended = DispatchSemaphore(value: 0), outputEnd = DispatchSemaphore(value: 0)
        run.onOutput = { chunk in
            guard let chunk else { state.exited(); done.signal(); outputEnd.signal(); return }
            if state.take(chunk) { done.signal() }
        }
        // its end as the process ends, not as its output ends (something it started may hold the output open)
        run.onTermination = { status, signaled in state.finished(status: status, signaled: signaled); ended.signal() }
        do { try run.start() } catch { return Answer(end: .couldNotStart) }
        var lines = controlLine(id: initializeID, subtype: "initialize")
        for (i, s) in subtypes.enumerated() { lines.append(controlLine(id: requestID(i), subtype: s)) }
        _ = run.write(lines)
        let timedOut = done.wait(timeout: .now() + timeout) == .timedOut
        // the stop, step by step: what ends it is said (an end already under way is waited for a moment first)
        let g = max(0, grace)
        func endsWithin(_ t: TimeInterval) -> Bool { ended.wait(timeout: .now() + t) == .success }
        let stop: Stop
        if endsWithin(0) || (state.outputEnded && endsWithin(g)) { stop = .byItself }
        else {
            run.closeInput()
            if endsWithin(g) { stop = .inputClosed }
            else {
                // a signal only to a process still running (never to a pid it may have left behind)
                if run.isRunning { kill(run.pid, SIGTERM) }
                if endsWithin(g) { stop = .terminated }
                else {
                    if run.isRunning { kill(run.pid, SIGKILL) }
                    // its end not heard back within 2 s: it was killed all the same
                    if !endsWithin(2) { state.finished(status: SIGKILL, signaled: true) }
                    stop = .killed
                }
            }
        }
        // after a timeout, wait up to one more grace for the output to end, so what it wrote as it ended is read (a
        // grandchild may hold the output open: never longer)
        if timedOut { _ = outputEnd.wait(timeout: .now() + g) }
        return state.answer(timedOut: timedOut, stop: stop)
    }

    /// One control request for `claude`'s input, ending in a newline.
    public static func controlLine(id: String, subtype: String) -> Data {
        let o: [String: Any] = ["type": "control_request", "request_id": id, "request": ["subtype": subtype]]
        var d = (try? JSONSerialization.data(withJSONObject: o, options: [.sortedKeys])) ?? Data()
        d.append(0x0A)
        return d
    }

    /// One line of `claude`'s output, as the ask reads it.
    public enum Event: Equatable, Sendable {
        /// `initialize` answered: its account (see `Answer.account`).
        case account([String: String])
        /// Another request answered (its id), with its `response` object as JSON (sorted keys).
        case response(id: String, Data)
        /// A request answered with an error.
        case error(id: String, text: String)
        case ignored
    }

    /// One output line: a `control_response` to `initialize` or to one of `ids` (the other requests' ids); anything else
    /// is ignored. `initialize`'s answer counts when it has an account (with or without models) or models (an account not
    /// given: it names nobody, a key or a token); with neither it is ignored.
    public static func event(_ line: Data, ids: [String] = []) -> Event {
        guard let o = (try? JSONSerialization.jsonObject(with: line)) as? [String: Any], o["type"] as? String == "control_response",
              let r = o["response"] as? [String: Any], let id = r["request_id"] as? String,
              id == initializeID || ids.contains(id) else { return .ignored }
        if r["subtype"] as? String == "error" { return .error(id: id, text: (r["error"] as? String) ?? "refused") }
        let answer = r["response"] as? [String: Any] ?? [:]
        if id == initializeID {
            // an answer with neither models nor an account says nothing about who it is: not an answer that names nobody
            guard answer["account"] is [String: Any] || answer["models"] is [Any] else { return .ignored }
            let a = answer["account"] as? [String: Any]
            var who: [String: String] = [:]
            for k in ["email", "organization"] {
                if let v = (a?[k] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines), !v.isEmpty { who[k] = v }
            }
            return .account(who)
        }
        let data = (try? JSONSerialization.data(withJSONObject: answer, options: [.sortedKeys])) ?? Data("{}".utf8)
        return data.count > replyMax ? .error(id: id, text: "too large") : .response(id: id, data)
    }

    /// What has come so far, from the output queue.
    final class Collected: @unchecked Sendable {
        private let lock = OSAllocatedUnfairLock()
        private var buffer = Data()
        /// The line under way grew past `lineMax`: what is left of it, up to its newline, is dropped.
        private var overlong = false
        private var account: [String: String]?, initializeError = false
        private var replies: [String: Reply] = [:]
        private var initialize: Initialize?
        private var ended = false
        private var exit: (status: Int32, signaled: Bool)?
        /// The other requests: id → subtype.
        let requests: [String: String]
        let ids: [String]

        init(requests subtypes: [String]) {
            ids = subtypes.indices.map(ClaudeAsk.requestID)
            requests = Dictionary(uniqueKeysWithValues: zip(ids, subtypes))
        }

        /// A chunk of output: true once every answer asked for has come.
        func take(_ chunk: Data) -> Bool {
            lock.lock(); defer { lock.unlock() }
            buffer.append(chunk)
            while let nl = buffer.firstIndex(of: 0x0A) {
                let line = Data(buffer[buffer.startIndex..<nl])
                buffer.removeSubrange(buffer.startIndex...nl)
                // the end of a line that grew past the cap is dropped with it, never parsed
                if overlong || line.count > ClaudeAsk.lineMax { overlong = false; continue }
                read(line)
            }
            // a line past the cap with no end yet: dropped as it comes (bounded memory), and its end with it
            if buffer.count > ClaudeAsk.lineMax { buffer.removeAll(); overlong = true }
            return complete
        }

        /// One output line (the lock held).
        private func read(_ line: Data) {
            if initialize == nil { initialize = ClaudeAsk.initializeAnswer(line) }
            switch ClaudeAsk.event(line, ids: ids) {
            case .account(let a): account = a
            case .response(let id, let d): if let s = requests[id] { replies[s] = .response(d) }
            case .error(let id, let text):
                if let s = requests[id] { replies[s] = .error(text) } else { initializeError = true }
            case .ignored: break
            }
        }

        /// Its output ended: a last line with no newline after it is read too.
        func exited() {
            lock.lock(); defer { lock.unlock() }
            ended = true
            if !buffer.isEmpty && !overlong { read(buffer) }
            buffer.removeAll(); overlong = false
        }

        /// Its output has ended (it has ended, or is ending, by itself).
        var outputEnded: Bool { lock.lock(); defer { lock.unlock() }; return ended }

        func finished(status: Int32, signaled: Bool) { lock.lock(); exit = (status, signaled); lock.unlock() }

        private var complete: Bool {
            let said = account != nil || initializeError
            return said && replies.count == requests.count
        }

        func answer(timedOut: Bool, stop: Stop) -> Answer {
            lock.lock(); defer { lock.unlock() }
            // every answer asked for came (a late one read as it ended too): answered; else timed out, or it ended with none
            let end: End = complete ? .answered : ended && stop == .byItself ? .exited : timedOut ? .timedOut : .exited
            return Answer(account: account, replies: replies, end: end, initialize: initialize, stop: stop,
                          exitStatus: exit?.status, signaled: exit?.signaled ?? false)
        }
    }

    /// `initialize`'s answer in one output line, its named fields only (`Initialize`); nil for any other line, an error
    /// answer, or one with neither an account nor a model list.
    public static func initializeAnswer(_ line: Data) -> Initialize? {
        guard let o = (try? JSONSerialization.jsonObject(with: line)) as? [String: Any], o["type"] as? String == "control_response",
              let r = o["response"] as? [String: Any], r["request_id"] as? String == initializeID, r["subtype"] as? String != "error",
              let answer = r["response"] as? [String: Any] else { return nil }
        let a = answer["account"] as? [String: Any], m = answer["models"] as? [Any]
        guard a != nil || m != nil else { return nil }
        let account = a.map { a -> [String: String] in
            var who: [String: String] = [:]
            for k in ["email", "organization"] {
                if let v = (a[k] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines), !v.isEmpty { who[k] = v }
            }
            return who
        }
        let models = m.map { $0.compactMap { ($0 as? [String: Any])?["value"] as? String } }
        return Initialize(account: account, models: models)
    }
}
