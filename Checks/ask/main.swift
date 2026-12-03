// Ask checks for ClaudeAuth's "ask" (Auth/WaitingAsk.swift, Auth/WaitingAskChannel.swift): the PermissionRequest entry, the
// helper Claude Code runs for it, and the app's side of the channel. Compiled against ClaudeAuth, Runs and ProfileCore only.
// Sample data only: a throwaway home, made-up sessions, a stand-in claude (a `sleep` whose pid is handed to the helper) and
// stand-in transcripts; never a real Claude Code folder, its settings or its sessions. Silent and headless: nothing here
// opens a window, reads the keyboard or the clipboard, plays a sound, or signals a process it did not start (by pid).
//
// Runs with HOME at Checks/.work/ask/home (Checks/run.sh sets and guards it); it makes files only there.

import Foundation
@testable import ClaudeAuth

setbuf(stdout, nil)
let home = NSHomeDirectory()
guard home.hasSuffix("/Checks/.work/ask/home") else { print("refusing: HOME is \(home)"); exit(2) }
var passed = 0, failed = 0
func check(_ ok: Bool, _ what: String, line: Int = #line) {
    if ok { passed += 1 } else { failed += 1; print("FAIL (line \(line)): \(what)") }
}
let fm = FileManager.default
func mkdir(_ p: String, _ mode: Int = 0o700) { try? fm.createDirectory(atPath: p, withIntermediateDirectories: true, attributes: [.posixPermissions: mode]) }
func write(_ p: String, _ s: String, mode: Int = 0o600) {
    try? fm.removeItem(atPath: p)
    fm.createFile(atPath: p, contents: Data(s.utf8), attributes: [.posixPermissions: mode])
}
func bytes(_ p: String) -> Data? { fm.contents(atPath: p) }
func text(_ p: String) -> String { bytes(p).map { String(decoding: $0, as: UTF8.self) } ?? "" }
func json(_ p: String) -> [String: Any]? { bytes(p).flatMap { (try? JSONSerialization.jsonObject(with: $0)) as? [String: Any] } }
func same(_ a: Any?, _ b: Any?) -> Bool { guard let a, let b else { return a == nil && b == nil }; return (a as AnyObject).isEqual(b) }
func mode(_ p: String) -> Int { ((try? fm.attributesOfItem(atPath: p))?[.posixPermissions] as? NSNumber)?.intValue ?? -1 }
func exists(_ p: String) -> Bool { var st = stat(); return lstat(p, &st) == 0 }
func names(_ d: String) -> [String] { ((try? fm.contentsOfDirectory(atPath: d)) ?? []).sorted() }
func pause(_ s: Double) { Thread.sleep(forTimeInterval: s) }
func now() -> Double { Date().timeIntervalSince1970 }

/// A profile's folder in the throwaway home, emptied.
func profile(_ name: String) -> AuthFolder {
    let p = home + "/" + name
    try? fm.removeItem(atPath: p)
    mkdir(p, 0o755)
    return AuthFolder(path: p, isDefault: false, home: home)
}
let version = "2.1.326 (Claude Code)"
let helper = home + "/App Support/cl kit's helper/ask-hook"
let sharedHelper = home + "/App Support/cl kit's helper/waiting-hook"
let log = home + "/App Support/logs/main.log"
mkdir((helper as NSString).deletingLastPathComponent)
mkdir((log as NSString).deletingLastPathComponent)

/// What a person might have: hooks of their own, one of them a PermissionRequest entry that isn't ours.
let userFile = """
{
  "model": "opus",
  "hooks": {
    "PreToolUse": [
      {
        "matcher": "Bash",
        "hooks": [
          {
            "type": "command",
            "command": "echo pre"
          }
        ]
      }
    ],
    "PermissionRequest": [
      {
        "matcher": "Write",
        "hooks": [
          {
            "type": "command",
            "command": "echo mine"
          }
        ]
      }
    ]
  }
}

"""

func refusal(_ f: () throws -> Any) -> ClaudeSettings.Refusal? { do { _ = try f(); return nil } catch let r as ClaudeSettings.Refusal { return r } catch { return nil } }
func parseJSON(_ s: String) -> [String: Any]? { (try? JSONSerialization.jsonObject(with: Data(s.utf8))) as? [String: Any] }
func ours(_ o: [String: Any]?) -> [[String: Any]] { Waiting.Ask.entries(o) }
func permissionGroups(_ o: [String: Any]?) -> [Any] { ((o?["hooks"] as? [String: Any])?["PermissionRequest"] as? [Any]) ?? [] }
func sharedEntries(_ o: [String: Any]?) -> Int {
    guard let all = o?["hooks"] as? [String: Any] else { return 0 }
    var n = 0
    for (_, groups) in all { for g in (groups as? [Any]) ?? [] { for h in ((g as? [String: Any])?["hooks"] as? [Any]) ?? [] {
        if Waiting.isOurs(sharedHelper)(h) { n += 1 } } } }
    return n
}

// ============ 1. the entry: install, again, replaced, removed; the shared entries beside it ============
do {
    let f = profile(".claude-ask")
    let path = ClaudeSettings(folder: f).path
    write(path, userFile, mode: 0o644)
    let ask = home + "/ask-entry"
    check(!Waiting.Ask.isInstalled(folder: f), "not installed to begin with")
    do {
        let plan = try Waiting.Ask.planInstall(helper: helper, ask: ask, folder: f, claudeVersion: version)
        check(text(path) == userFile && !plan.isEmpty, "planning writes nothing")
        let backup = URL(fileURLWithPath: home + "/ask-backup.json")
        try Waiting.Ask.install(helper: helper, ask: ask, folder: f, backup: backup, claudeVersion: version)
        check(bytes(backup.path) == Data(userFile.utf8) && mode(backup.path) == 0o600, "the backup: the file as it was, owner only")
        let o = json(path)
        check(Waiting.Ask.isInstalled(folder: f) && ours(o).count == 1, "installed: exactly one entry")
        let groups = permissionGroups(o)
        check(groups.count == 2 && same(groups[0], permissionGroups(parseJSON(userFile)).first),
              "the person's own PermissionRequest group first, unchanged; ours after it")
        let e = ours(o).first ?? [:]
        let g = (groups.last as? [String: Any]) ?? [:]
        check(g["matcher"] == nil && (g["hooks"] as? [Any])?.count == 1, "no matcher (every tool), one entry in its own group")
        check(e["type"] as? String == "command", "a command")
        check(e["async"] == nil, "not async: an answer is waited for")
        check(e["onFailure"] == nil, "onFailure unset")
        check((e["timeout"] as? Int) == Waiting.Ask.defaultCap + Waiting.Ask.margin && Waiting.Ask.timeout(cap: 120) == 135,
              "the timeout is set: the helper's wait plus a margin (135), never the default 600: \(String(describing: e["timeout"]))")
        check((e["command"] as? String)?.hasPrefix(": cl_kit_ask; [ -x ") == true && (e["command"] as? String)?.hasSuffix(" 120; exit 0") == true,
              "the command: marked, run only while the helper is there, the cap given, a success always")
        check(Waiting.Ask.installed(helper: helper, ask: ask, folder: f), "installed as it would be added now")
        check(!Waiting.Ask.installed(helper: helper + "2", ask: ask, folder: f) && !Waiting.Ask.installed(helper: helper, ask: ask, cap: 60, folder: f),
              "another helper or cap is not the same entry")
        // the exact JSON for Details
        let h = profile(".claude-ask-details")
        let d = Waiting.Ask.details(helper: helper, ask: ask, folder: h)
        _ = try? Waiting.Ask.install(helper: helper, ask: ask, folder: h, backup: nil, claudeVersion: version)
        check(same((try? JSONSerialization.jsonObject(with: Data(d.utf8))) as? [String: Any], json(ClaudeSettings(folder: h).path)), "Details is the exact JSON added")

        // again: nothing to do, one entry
        check(try Waiting.Ask.planInstall(helper: helper, ask: ask, folder: f, claudeVersion: version).isEmpty, "installing again changes nothing")
        try Waiting.Ask.install(helper: helper, ask: ask, folder: f, backup: nil, claudeVersion: version)
        check(ours(json(path)).count == 1, "still one entry after a second install")

        // an older or another app's copy (another helper, ask folder and cap) is replaced, not joined
        try Waiting.Ask.install(helper: home + "/Other App/ask-hook", ask: home + "/other-ask", cap: 60, folder: f, backup: nil, claudeVersion: version)
        let swapped = json(path)
        check(ours(swapped).count == 1 && Waiting.Ask.installed(helper: home + "/Other App/ask-hook", ask: home + "/other-ask", cap: 60, folder: f)
              && (ours(swapped).first?["timeout"] as? Int) == 75, "another app's install replaces the entry: one, the new one, timeout 75")
        try Waiting.Ask.install(helper: helper, ask: ask, folder: f, backup: nil, claudeVersion: version)
        check(ours(json(path)).count == 1 && Waiting.Ask.installed(helper: helper, ask: ask, folder: f), "and back: one entry, ours")

        // removal: ours out, the person's group kept, the file back byte for byte (their PermissionRequest list was not empty)
        try Waiting.Ask.remove(folder: f, backup: nil)
        check(!Waiting.Ask.isInstalled(folder: f) && ours(json(path)).isEmpty, "removed")
        check(text(path) == userFile, "install then remove: the file back byte for byte")
        check(try Waiting.Ask.planRemove(folder: f).isEmpty, "removing again changes nothing")
    } catch { check(false, "entry: refused \(error)") }

    // the caps
    for (cap, want) in [(1, 20), (5, 20), (120, 135), (540, 555), (9999, 555), (-4, 20)] {
        let c = profile(".claude-ask-cap")
        _ = try? Waiting.Ask.install(helper: helper, ask: home + "/a", cap: cap, folder: c, backup: nil, claudeVersion: version)
        check((ours(json(ClaudeSettings(folder: c).path)).first?["timeout"] as? Int) == want, "cap \(cap): timeout \(want)")
    }

    // a copy by hand: marked, async, no timeout, inside a group of the person's; and a second marked entry elsewhere
    let m = profile(".claude-ask-foreign")
    let foreign = """
    {"hooks":{"PermissionRequest":[{"hooks":[{"type":"command","command":"echo theirs"},{"type":"command","command":": cl_kit_ask; [ -x '/old/helper' ] && '/old/helper' '/old/ask'; exit 0","async":true}]},{"matcher":"Bash","hooks":[{"type":"command","command":": cl_kit_ask; true","timeout":5}]}]}}
    """
    write(ClaudeSettings(folder: m).path, foreign)
    check(!Waiting.Ask.isInstalled(folder: m), "two copies, one async and without a timeout: not installed")
    do {
        try Waiting.Ask.install(helper: helper, ask: home + "/ask-entry", folder: m, backup: nil, claudeVersion: version)
        let o = json(ClaudeSettings(folder: m).path)
        check(ours(o).count == 1 && Waiting.Ask.isInstalled(folder: m), "foreign copies recognised and replaced by exactly one")
        check(String(describing: permissionGroups(o)).contains("echo theirs"), "the person's entry in that group kept")
        check(!String(describing: permissionGroups(o)).contains("/old/helper"), "the old helper's entry gone")
        try Waiting.Ask.remove(folder: m, backup: nil)
        check(ours(json(ClaudeSettings(folder: m).path)).isEmpty && String(describing: json(ClaudeSettings(folder: m).path)).contains("echo theirs"),
              "removal takes ours only")
    } catch { check(false, "foreign: refused \(error)") }
    // not well formed: async true, a timeout of true, 1.5
    for (name, entry) in [("async", #"{"type":"command","command":": cl_kit_ask; x","timeout":9,"async":true}"#),
                          ("no timeout", #"{"type":"command","command":": cl_kit_ask; x"}"#),
                          ("timeout true", #"{"type":"command","command":": cl_kit_ask; x","timeout":true}"#),
                          ("timeout 1.5", #"{"type":"command","command":": cl_kit_ask; x","timeout":1.5}"#),
                          ("not a command", #"{"type":"prompt","command":": cl_kit_ask; x","timeout":9}"#)] {
        let c = profile(".claude-ask-shape")
        write(ClaudeSettings(folder: c).path, #"{"hooks":{"PermissionRequest":[{"hooks":[\#(entry)]}]}}"#)
        check(!Waiting.Ask.isInstalled(folder: c), "\(name): can't answer, so not installed")
    }

    // refused below the minimum Claude Code
    check((try? Waiting.Ask.planInstall(helper: helper, ask: "/a", folder: profile(".claude-ask-old"), claudeVersion: "2.1.325 (Claude Code)")) == nil
          && (try? Waiting.Ask.planInstall(helper: helper, ask: "/a", folder: profile(".claude-ask-old"), claudeVersion: nil)) == nil,
          "refused for an older Claude Code or none known")
    // a file that is a link: refused, left alone (the shared writer's care)
    let l = profile(".claude-ask-link")
    write(home + "/target.json", "{}\n"); try? fm.createSymbolicLink(atPath: ClaudeSettings(folder: l).path, withDestinationPath: home + "/target.json")
    check(refusal { try Waiting.Ask.planInstall(helper: helper, ask: "/a", folder: l, claudeVersion: version) } == .link, "a settings.json that is a link: refused")
}

// ============ 2. the shared entries and this one: neither adds or removes the other ============
do {
    check(!Waiting.hooks.contains { $0.event == Waiting.Ask.event }, "the shared hooks don't name PermissionRequest")
    for layout in [userFile, "{}\n", #"{"model":"opus"}"#] {
        // the app that only lists: installs the shared entries, then turns them off; this entry never appears
        let a = profile(".claude-co-audit")
        write(ClaudeSettings(folder: a).path, layout)
        do {
            try Waiting.install(helper: sharedHelper, log: log, folder: a, backup: nil, claudeVersion: version)
            let o = json(ClaudeSettings(folder: a).path)
            check(ours(o).isEmpty && !Waiting.Ask.isInstalled(folder: a) && sharedEntries(o) == 6, "cl_audit's install adds the six shared entries and no ask entry")
            check(same(permissionGroups(o), permissionGroups(parseJSON(layout))), "its PermissionRequest list is as it was")
            try Waiting.remove(helper: sharedHelper, folder: a, backup: nil)
            check(text(ClaudeSettings(folder: a).path) == layout, "its turn-off: the file back byte for byte, no ask entry made or removed")
        } catch { check(false, "audit-only: refused \(error)") }

        // both on one folder, in either order
        for askFirst in [true, false] {
            let b = profile(".claude-co-both")
            write(ClaudeSettings(folder: b).path, layout)
            do {
                if askFirst { try Waiting.Ask.install(helper: helper, ask: home + "/ask-entry", folder: b, backup: nil, claudeVersion: version) }
                try Waiting.install(helper: sharedHelper, log: log, folder: b, backup: nil, claudeVersion: version)
                if !askFirst { try Waiting.Ask.install(helper: helper, ask: home + "/ask-entry", folder: b, backup: nil, claudeVersion: version) }
                var o = json(ClaudeSettings(folder: b).path)
                check(sharedEntries(o) == 6 && ours(o).count == 1 && Waiting.installed(helper: sharedHelper, log: log, folder: b) && Waiting.Ask.isInstalled(folder: b),
                      "both: six shared entries and one ask entry (ask first: \(askFirst))")
                let before = ours(o)
                // the shared turn-off leaves the ask entry exactly as it was
                try Waiting.remove(helper: sharedHelper, folder: b, backup: nil)
                o = json(ClaudeSettings(folder: b).path)
                check(sharedEntries(o) == 0 && same(ours(o), before) && Waiting.Ask.isInstalled(folder: b), "cl_audit's turn-off takes the shared entries, leaves the ask entry")
                // the shared install again: still one ask entry
                try Waiting.install(helper: sharedHelper, log: log, folder: b, backup: nil, claudeVersion: version)
                try Waiting.install(helper: sharedHelper + "-moved", log: log, folder: b, backup: nil, claudeVersion: version)
                o = json(ClaudeSettings(folder: b).path)
                check(ours(o).count == 1 && Waiting.Ask.isInstalled(folder: b), "shared installs (a moved helper too) leave one ask entry")
                // this one's removal leaves the shared entries
                try Waiting.remove(helper: sharedHelper + "-moved", folder: b, backup: nil)
                try Waiting.install(helper: sharedHelper, log: log, folder: b, backup: nil, claudeVersion: version)
                try Waiting.Ask.remove(folder: b, backup: nil)
                o = json(ClaudeSettings(folder: b).path)
                check(ours(o).isEmpty && sharedEntries(o) == 6 && Waiting.installed(helper: sharedHelper, log: log, folder: b), "the ask removal leaves the six shared entries")
                try Waiting.remove(helper: sharedHelper, folder: b, backup: nil)
                check(text(ClaudeSettings(folder: b).path) == layout, "everything out: the file back byte for byte")
            } catch { check(false, "both: refused \(error)") }
        }
    }
}

// ============ 3. the helper ============
func payloadJSON(_ o: [String: Any]) -> String { String(decoding: try! JSONSerialization.data(withJSONObject: o), as: UTF8.self) }

/// One run of a program: its output (stdout and stderr together) read at the end, its pid known, ended by its pid only.
final class Proc {
    let p = Process()
    let out = Pipe()
    init(_ exe: String, _ args: [String], input: String = "", env: [String: String] = [:], cwd: String = home) {
        p.executableURL = URL(fileURLWithPath: exe)
        p.arguments = args
        p.environment = ["PATH": "/usr/bin:/bin"].merging(env) { $1 }
        p.currentDirectoryURL = URL(fileURLWithPath: cwd)
        let i = Pipe()
        p.standardInput = i; p.standardOutput = out; p.standardError = out
        do { try p.run() } catch { return }
        try? i.fileHandleForWriting.write(contentsOf: Data(input.utf8))
        try? i.fileHandleForWriting.close()
        Proc.all.append(self)
    }
    static var all: [Proc] = []
    var pid: Int32 { p.processIdentifier }
    var running: Bool { p.isRunning }
    /// Waits up to `s` seconds: its status and output, or nil while it runs.
    func finish(_ s: Double, tick: () -> Void = {}) -> (status: Int32, out: String)? {
        let end = now() + s
        while p.isRunning && now() < end { tick(); pause(0.02) }
        guard !p.isRunning else { return nil }
        let o = out.fileHandleForReading.readDataToEndOfFile()
        return (p.terminationStatus, String(decoding: o, as: UTF8.self))
    }
    func signal(_ sig: Int32) { if p.isRunning { kill(pid, sig) } }
}
/// A stand-in claude: a process that only sleeps. Its pid is what the helper is told.
func fakeClaude() -> Proc { Proc("/bin/sleep", ["300"]) }

var askN = 0
struct Ask {
    let dir: String
    var req: String { dir + "/req" }
    var ans: String { dir + "/ans" }
    var end: String { dir + "/end" }
    var hb: String { dir + "/heartbeat" }
    /// The heartbeat renewed the way the listener does it: a new file renamed over the old, so there is never a moment without one.
    func beat() {
        let t = dir + "/.hb-tmp"
        write(t, "\(getpid())\n")
        rename(t, hb)
    }
    func requests() -> [String] { names(req).filter { !$0.hasPrefix(".") } }
    func waitRequest(_ s: Double = 5) -> String? {
        let t = now() + s
        while now() < t { if let r = requests().first { return r }; beat(); pause(0.02) }
        return nil
    }
}
/// A listening ask folder in the throwaway home (the heartbeat is this process's own pid, alive for as long as the suite).
func newAsk() -> Ask {
    askN += 1
    let a = Ask(dir: home + "/ask-\(askN)")
    try? fm.removeItem(atPath: a.dir)
    for d in [a.dir, a.req, a.ans, a.end] { mkdir(d) }
    a.beat()
    return a
}
func setAge(_ p: String, secondsAgo: Double) { try? fm.setAttributes([.modificationDate: Date().addingTimeInterval(-secondsAgo)], ofItemAtPath: p) }

let secret = "SECRET-tool-input-words"
func perm(_ extra: [String: Any] = [:], transcript: String? = nil) -> String {
    var o: [String: Any] = ["hook_event_name": "PermissionRequest", "session_id": "sess-1", "cwd": "/Users/sample/my-app", "tool_name": "Bash",
                            "tool_input": ["command": "echo \(secret) \"quoted\"", "description": "x/y"], "permission_mode": "default",
                            "prompt_id": "p1", "effort": "high", "permission_suggestions": [["type": "addRules"]]]
    if let transcript { o["transcript_path"] = transcript }
    return payloadJSON(o.merging(extra) { $1 })
}
let allowJSON = #"{"hookSpecificOutput":{"hookEventName":"PermissionRequest","decision":{"behavior":"allow"}}}"#
let denyJSON = #"{"hookSpecificOutput":{"hookEventName":"PermissionRequest","decision":{"behavior":"deny","message":"Denied from cl_quick"}}}"#
func askHelper(_ ask: Ask, input: String, claude: Int32?, folder: String = home + "/cf-none", cap: Int = 20, env: [String: String] = [:]) -> Proc {
    var e = env
    if let claude { e["CLAUDE_PID"] = String(claude) }
    return Proc(helper, [ask.dir, folder, String(cap)], input: input, env: e)
}
func header(_ ask: Ask, _ id: String) -> [String] { (text(ask.req + "/" + id).split(separator: "\n", maxSplits: 1).first.map(String.init) ?? "").components(separatedBy: "\t") }

do {
    check(Waiting.Ask.writeHelper(to: URL(fileURLWithPath: helper)), "the helper written")
    check(mode(helper) == 0o700, "the helper: owner only, runnable: \(String(mode(helper), radix: 8))")
    check(Waiting.Ask.helperScript.hasPrefix("#!/bin/zsh -f\n") && !Waiting.Ask.helperScript.contains("\\#("), "the helper is zsh, its interpolations filled")
    check(Waiting.Ask.denyMessage == "Denied from cl_quick" && Waiting.Ask.denyMessage.allSatisfy { $0.isLetter || $0 == " " || $0 == "_" }, "the denial's words: fixed, JSON-safe")

    // ---- nobody listening: nothing, at once
    var worst = 0.0
    func instant(_ what: String, _ a: Ask?, claude: Int32? = getpid(), setup: () -> Void = {}) {
        setup()
        let t = now()
        let r = Proc(helper, [(a?.dir ?? home + "/no-such-ask"), home + "/cf-none", "20"], input: perm(), env: claude.map { ["CLAUDE_PID": String($0)] } ?? [:]).finish(5)
        let took = now() - t
        worst = max(worst, took)
        check(r?.status == 0 && r?.out == "" && took < 1.0, "\(what): exit 0, no output, at once (\(Int(took * 1000)) ms)")
        if let a { check(a.requests().isEmpty && names(a.end).isEmpty && names(a.ans).isEmpty, "\(what): nothing written") }
    }
    instant("no ask folder", nil)
    do { let a = newAsk(); try? fm.removeItem(atPath: a.hb); instant("no heartbeat", a) }
    do { let a = newAsk(); setAge(a.hb, secondsAgo: 3600); instant("a stale heartbeat", a) }
    do { let a = newAsk(); setAge(a.hb, secondsAgo: 30); instant("a heartbeat 30 s old", a) }
    do { let a = newAsk(); try? fm.setAttributes([.modificationDate: Date().addingTimeInterval(3600)], ofItemAtPath: a.hb); instant("a heartbeat from an hour ahead", a) }
    do {
        let gone = Proc("/usr/bin/true", []); _ = gone.finish(5)
        let a = newAsk(); write(a.hb, "\(gone.pid)\n"); instant("a heartbeat of a process that is gone", a)
        let b = newAsk(); write(b.hb, "not a pid\n"); instant("a heartbeat that holds no pid", b)
        let c = newAsk(); write(c.hb, String(repeating: "1", count: 40)); instant("a heartbeat that is too large", c)
    }
    do { let a = newAsk(); try? fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: a.dir); instant("a folder others can enter", a) }
    do { let a = newAsk(); try? fm.setAttributes([.posixPermissions: 0o770], ofItemAtPath: a.req); instant("a req folder open to a group", a) }
    do {
        let a = newAsk(); try? fm.removeItem(atPath: a.hb)
        write(home + "/hb-target", "\(getpid())\n"); try? fm.createSymbolicLink(atPath: a.hb, withDestinationPath: home + "/hb-target")
        instant("a heartbeat that is a link", a)
    }
    do {
        let a = newAsk(); try? fm.removeItem(atPath: a.ans)
        mkdir(home + "/ans-target"); try? fm.createSymbolicLink(atPath: a.ans, withDestinationPath: home + "/ans-target")
        instant("an ans folder that is a link", a)
    }
    do { let a = newAsk(); try? fm.removeItem(atPath: a.end); instant("no end folder", a) }
    do {
        // the ask folder itself a link to a good one
        let a = newAsk(); let l = home + "/ask-link"; try? fm.removeItem(atPath: l); try? fm.createSymbolicLink(atPath: l, withDestinationPath: a.dir)
        let r = Proc(helper, [l, home + "/cf-none", "20"], input: perm(), env: ["CLAUDE_PID": String(getpid())]).finish(5)
        check(r?.status == 0 && r?.out == "" && a.requests().isEmpty, "the ask folder a link: nothing")
    }
    for _ in 0..<4 { instant("again, none listening", nil) }
    check(worst < 1.0, "the slowest of the instant runs: \(Int(worst * 1000)) ms")

    // ---- things that are never asked
    do {
        let a = newAsk()
        for (what, input) in [("AskUserQuestion", perm(["tool_name": "AskUserQuestion"])), ("another event", perm(["hook_event_name": "PreToolUse"])),
                              ("no tool name", perm(["tool_name": ""])), ("not JSON", "this is not json"), ("an empty input", ""),
                              ("over 256 KB", perm(["tool_input": ["command": String(repeating: "x", count: 300_000)]]))] {
            let r = askHelper(a, input: input, claude: getpid()).finish(5)
            check(r?.status == 0 && r?.out == "" && a.requests().isEmpty && names(a.end).isEmpty, "\(what): no output, no request, no mark")
        }
        let r = askHelper(a, input: perm(), claude: nil, env: [:])   // no CLAUDE_PID: the walk finds the check process (below)
        check(a.waitRequest() != nil, "a request made without CLAUDE_PID: claude found by its ancestors")
        r.signal(SIGTERM); _ = r.finish(5)
    }

    // ---- allow, deny, and answers that aren't
    func parseRequest(_ s: String) -> Waiting.Ask.Request? { Waiting.Ask.Request.parse(Data(s.utf8)) }
    func answerCase(_ what: String, _ body: String?, want: String, end: String, link: Bool = false, input: String? = nil) {
        let a = newAsk(), c = fakeClaude()
        let h = askHelper(a, input: input ?? perm(), claude: c.pid)
        guard let id = a.waitRequest() else { check(false, "\(what): no request"); h.signal(SIGKILL); c.signal(SIGKILL); return }
        let file = text(a.req + "/" + id)
        if what == "allow" {
            let hd = header(a, id)
            check(hd.count == 7 && hd[0] == "a1" && hd[1] == id && hd[3] == String(h.pid) && hd[4] == String(c.pid) && hd[6] == "20", "the header: id, the helper's and claude's pid, the cap: \(hd)")
            check(hd[2] == String(id.split(separator: "-")[0]) && abs(Double(hd[2])! / 1000 - now()) < 10, "the time in ms")
            check(hd[5] == "" || hd[5].hasPrefix("tty"), "a tty name, or none for a process without one: \(hd[5])")
            check(mode(a.req + "/" + id) == 0o600, "the request file is owner only")
            let rq = parseRequest(file)
            check(rq?.session == "sess-1" && rq?.tool == "Bash" && rq?.cwd == "/Users/sample/my-app" && rq?.permissionMode == "default"
                  && rq?.toolInput.contains(secret) == true && rq?.claudePid == c.pid && rq?.helperPid == h.pid, "the request holds the session, tool, whole input, mode, claude and helper pids")
            check(a.requests().count == 1 && names(a.req).count == 1, "one request, no temp file left")
        }
        if let body {
            if link { write(home + "/ans-secret", body); try? fm.createSymbolicLink(atPath: a.ans + "/" + id, withDestinationPath: home + "/ans-secret") }
            else { write(a.ans + "/" + id, body) }
        }
        let r = h.finish(5, tick: a.beat)
        check(r?.status == 0 && r?.out == want, "\(what): \(r?.out ?? "still running")")
        check(a.requests().isEmpty && names(a.ans).isEmpty, "\(what): its request and answer are gone")
        check(names(a.end) == [id] && text(a.end + "/" + id) == end + "\n", "\(what): the end mark is \(end): \(names(a.end)) \(text(a.end + "/" + id))")
        check(!names(a.end).contains { text(a.end + "/" + $0).contains(secret) } && !(r?.out ?? "").contains(secret), "\(what): the tool's input is nowhere left")
        c.signal(SIGKILL)
    }
        answerCase("allow", "allow\n", want: allowJSON, end: "answered")
    answerCase("deny", "deny\n", want: denyJSON, end: "answered")
    answerCase("allow, no newline", "allow", want: allowJSON, end: "answered")
    for (what, body) in [("a word that isn't one", "maybe\n"), ("capitals", "ALLOW\n"), ("a space first", " allow\n"), ("a second word", "allow deny\n"),
                         ("empty", ""), ("a long file", String(repeating: "allow\n", count: 100)), ("JSON", #"{"behavior":"allow"}"#)] {
        answerCase("garbage, \(what)", body, want: "", end: "ignored")
    }
    answerCase("an answer that is a link", "allow\n", want: "", end: "ignored", link: true)
    check(true, "answers done")
    // the denial's JSON is JSON, and says what the brief says
    do {
        let d = (try? JSONSerialization.jsonObject(with: Data(denyJSON.utf8))) as? [String: Any]
        let dec = ((d?["hookSpecificOutput"] as? [String: Any])?["decision"]) as? [String: Any]
        check(dec?["behavior"] as? String == "deny" && dec?["message"] as? String == Waiting.Ask.denyMessage, "the deny JSON parses: behavior and the fixed message")
    }

    // ---- it stops early, prints nothing, and leaves its word
    func early(_ what: String, end: String, within: Double = 6, cap: Int = 20, folder: String = home + "/cf-none", prepare: (Ask, String) -> Void = { _, _ in },
               beats: Bool = true, trigger: (Ask, Proc, String, String) -> Void, transcript: String? = nil) {
        let a = newAsk(), c = fakeClaude()
        let tp = transcript ?? home + "/transcript-\(askN).jsonl"
        write(tp, #"{"type":"assistant","message":{"content":[{"type":"text","text":"before the call"}]}}"# + "\n")
        prepare(a, tp)
        let h = askHelper(a, input: perm(transcript: tp), claude: c.pid, folder: folder, cap: cap)
        guard let id = a.waitRequest() else { check(false, "\(what): no request"); h.signal(SIGKILL); c.signal(SIGKILL); return }
        let t0 = now()
        trigger(a, c, id, tp)
        let r = h.finish(within, tick: { if beats { a.beat() } })
        let took = now() - t0
        check(r?.status == 0 && r?.out == "", "\(what): exit 0, no output (\(r?.out ?? "still running"))")
        check(r != nil && took < within, "\(what): ended by itself within \(within) s (\(String(format: "%.1f", took)) s)")
        check(a.requests().isEmpty && names(a.ans).isEmpty, "\(what): request and answer gone")
        check(names(a.end) == [id] && text(a.end + "/" + id) == end + "\n", "\(what): the mark says \(end): \(text(a.end + "/" + (names(a.end).first ?? "")))")
        h.signal(SIGKILL); c.signal(SIGKILL)
    }
    early("a stale heartbeat", end: "gone", beats: false, trigger: { a, _, _, _ in setAge(a.hb, secondsAgo: 60) })
    early("the heartbeat taken away", end: "gone", beats: false, trigger: { a, _, _, _ in try? fm.removeItem(atPath: a.hb) })
    early("the app's pid gone", end: "gone", beats: false, trigger: { a, _, _, _ in
        let dead = Proc("/usr/bin/true", []); _ = dead.finish(5); write(a.hb, "\(dead.pid)\n") })
    early("claude exits", end: "gone", trigger: { _, c, _, _ in c.signal(SIGKILL) })
    early("the person answers in the terminal (a tool result in the transcript)", end: "elsewhere", trigger: { _, _, _, tp in
        pause(0.5)
        if let h = FileHandle(forWritingAtPath: tp) { h.seekToEndOfFile(); h.write(Data((#"{"parentUuid":"a","type":"user","message":{"role":"user","content":[{"type":"tool_result","content":"ok"}]}}"# + "\n").utf8)); try? h.close() }
    })
    early("the person refuses in the terminal (a user line, spaced)", end: "elsewhere", trigger: { _, _, _, tp in
        if let h = FileHandle(forWritingAtPath: tp) { h.seekToEndOfFile(); h.write(Data((#"{"type": "user","message":"[Request interrupted by user for tool use]"}"# + "\n").utf8)); try? h.close() }
    })
    early("the cap runs out", end: "timeout", within: 8, cap: 2, trigger: { _, _, _, _ in })
    early("the session's own status turns busy", end: "elsewhere", within: 8, folder: home + "/cf-status", prepare: { _, _ in
        try? fm.removeItem(atPath: home + "/cf-status"); mkdir(home + "/cf-status/sessions", 0o755) },
        trigger: { a, c, _, _ in
            let f = home + "/cf-status/sessions/\(c.pid).json"
            // set before the request began (an earlier busy), and a waiting one set after: neither moves it on
            write(f, #"{"sessionId":"sess-1","status":"busy","statusUpdatedAt":\#(Int((now() - 30) * 1000))}"#)
            for _ in 0..<130 { a.beat(); pause(0.02) }
            check(a.requests().count == 1, "a busy status older than the request, and one still waiting: the request stays")
            write(f, #"{"sessionId":"sess-1","status":"waiting","statusUpdatedAt":\#(Int((now() + 2) * 1000))}"#)
            for _ in 0..<130 { a.beat(); pause(0.02) }
            check(a.requests().count == 1, "a waiting status set after the request: the request stays")
            write(f, #"{"sessionId":"sess-1","status":"busy","statusUpdatedAt":\#(Int((now() + 2) * 1000))}"#)
        })

    // transcript growth that isn't the person: the helper goes on and still delivers an answer
    do {
        let a = newAsk(), c = fakeClaude(), tp = home + "/transcript-bookkeeping.jsonl"
        write(tp, #"{"type":"assistant"}"# + "\n")
        let h = askHelper(a, input: perm(transcript: tp), claude: c.pid)
        if let id = a.waitRequest() {
            if let f = FileHandle(forWritingAtPath: tp) { f.seekToEndOfFile(); f.write(Data((#"{"type":"attachment","attachment":{"type":"hook_success"}}"# + "\n" + #"{"type":"system","text":"user"}"# + "\n").utf8)); try? f.close() }
            for _ in 0..<60 { a.beat(); pause(0.02) }
            check(h.running && a.requests() == [id], "bookkeeping lines in the transcript don't end the request")
            write(a.ans + "/" + id, "allow\n")
            check(h.finish(5, tick: a.beat)?.out == allowJSON, "and the answer is still delivered")
        } else { check(false, "bookkeeping: no request") }
        c.signal(SIGKILL)
    }

    // ---- SIGTERM and HUP: cleaned up, a word left, nothing printed
    for sig in [SIGTERM, SIGHUP, SIGINT] {
        let a = newAsk(), c = fakeClaude()
        let h = askHelper(a, input: perm(), claude: c.pid)
        guard let id = a.waitRequest() else { check(false, "signal \(sig): no request"); h.signal(SIGKILL); c.signal(SIGKILL); continue }
        h.signal(sig)
        let r = h.finish(5)
        check(r?.status == 0 && r?.out == "", "signal \(sig): exit 0, nothing printed (\(r?.out ?? "still running"))")
        check(a.requests().isEmpty && names(a.ans).isEmpty && !names(a.req).contains { $0.hasPrefix(".") }, "signal \(sig): request, answer and temp files gone")
        check(names(a.end).count == 1 && names(a.end).first == id, "signal \(sig): an end mark left")
        c.signal(SIGKILL)
    }

    // ---- claude's pid: CLAUDE_PID, else the first ancestor that isn't a shell
    do {
        let a = newAsk()
        let direct = askHelper(a, input: perm(), claude: nil)
        if let id = a.waitRequest() {
            check(header(a, id)[4] == String(getpid()), "no CLAUDE_PID: the parent (not a shell) is claude: \(header(a, id)[4]) vs \(getpid())")
        } else { check(false, "direct: no request") }
        direct.signal(SIGTERM); _ = direct.finish(5)
        let viaSh = Proc("/bin/sh", ["-c", "\(SignInScript.q(helper)) \(SignInScript.q(a.dir)) \(SignInScript.q(home + "/cf-none")) 20; exit 0"], input: perm())
        if let id = a.waitRequest() {
            check(header(a, id)[4] == String(getpid()), "through sh -c as Claude Code runs it: the shell is skipped, claude found: \(header(a, id)[4])")
        } else { check(false, "via sh: no request") }
        if let id = a.requests().first { write(a.ans + "/" + id, "allow\n") }
        _ = viaSh.finish(5, tick: a.beat)
        let dead = Proc("/usr/bin/true", []); _ = dead.finish(5)
        let stale = askHelper(a, input: perm(), claude: dead.pid)
        if let id = a.waitRequest() { check(header(a, id)[4] == String(getpid()), "a CLAUDE_PID that is gone is not trusted: the ancestors decide") } else { check(false, "stale pid: no request") }
        stale.signal(SIGTERM); _ = stale.finish(5)
        let junk = askHelper(a, input: perm(), claude: nil, env: ["CLAUDE_PID": "abc; rm -rf /"])
        if let id = a.waitRequest() { check(header(a, id)[4] == String(getpid()), "a CLAUDE_PID with junk in it is not trusted") } else { check(false, "junk pid: no request") }
        junk.signal(SIGTERM); _ = junk.finish(5)
    }

    // ---- the entry's command, run as Claude Code runs it (sh -c)
    do {
        let a = newAsk()
        let cmd = Waiting.Ask.command(helper: helper, ask: a.dir, folder: home + "/cf-none", cap: 30)
        let c = fakeClaude()
        let run = Proc("/bin/sh", ["-c", cmd], input: perm(), env: ["CLAUDE_PID": String(c.pid)])
        if let id = a.waitRequest() {
            check(header(a, id)[6] == "30", "the entry's command passes the cap")
            write(a.ans + "/" + id, "deny\n")
            let r = run.finish(5, tick: a.beat)
            check(r?.status == 0 && r?.out == denyJSON, "the entry's command, run by sh: the denial")
        } else { check(false, "entry command: no request") }
        c.signal(SIGKILL)
        let gone = Proc("/bin/sh", ["-c", Waiting.Ask.command(helper: home + "/no/such/helper", ask: a.dir, folder: home, cap: 30)], input: perm()).finish(5)
        check(gone?.status == 0 && gone?.out == "", "the helper gone: the command does nothing and succeeds")
        check(Waiting.Ask.command(helper: "/A B/it's", ask: "/L/a", folder: "/F/c", cap: 1) == #": cl_kit_ask; [ -x '/A B/it'\''s' ] && '/A B/it'\''s' '/L/a' '/F/c' 5; exit 0"#,
              "the command: quoted, the cap clamped")
    }
}

// ============ 4. the request as a value ============
do {
    let a = newAsk(), c = fakeClaude()
    let h = askHelper(a, input: perm(transcript: "/Users/sample/t.jsonl"), claude: c.pid, cap: 33)
    if let id = a.waitRequest() {
        let file = bytes(a.req + "/" + id) ?? Data()
        let r = Waiting.Ask.Request.parse(file)
        check(r?.id == id && r?.session == "sess-1" && r?.tool == "Bash" && r?.cwd == "/Users/sample/my-app" && r?.folder == "my-app", "parsed: id, session, tool, cwd, folder")
        check(r?.permissionMode == "default" && r?.transcript == "/Users/sample/t.jsonl" && r?.claudePid == c.pid && r?.helperPid == h.pid && r?.cap == 33, "parsed: mode, transcript, pids, cap")
        check(r?.toolInputObject?["command"] as? String == "echo \(secret) \"quoted\"" && r?.toolInputObject?["description"] as? String == "x/y", "the tool's input whole, quotes and slashes kept")
        check(r.map { abs($0.time.timeIntervalSince1970 - now()) < 10 && $0.expires == $0.time.addingTimeInterval(33) } == true, "time and expiry")
        let s = String(decoding: file, as: UTF8.self)
        let nl = s.firstIndex(of: "\n")!
        let hd = String(s[s.startIndex..<nl]), body = String(s[s.index(after: nl)...])
        func bad(_ what: String, _ t: String) { check(Waiting.Ask.Request.parse(Data(t.utf8)) == nil, "refused: \(what)") }
        let parts = hd.components(separatedBy: "\t")
        func with(_ i: Int, _ v: String) -> String { var p = parts; p[i] = v; return p.joined(separator: "\t") + "\n" + body }
        bad("a header with six fields", parts.dropLast().joined(separator: "\t") + "\n" + body)
        bad("another version", with(0, "a2")); bad("an id with a slash", with(1, "../x")); bad("an empty id", with(1, ""))
        bad("a time of 0", with(2, "0")); bad("a helper pid of 0", with(3, "0")); bad("a claude pid of text", with(4, "x"))
        bad("a tty with a space", with(5, "tty 1")); bad("a cap of 0", with(6, "0")); bad("a cap over 900", with(6, "901"))
        bad("no newline", hd); bad("no payload", hd + "\n"); bad("a payload that isn't JSON", hd + "\n{nope")
        bad("another event", hd + "\n" + body.replacingOccurrences(of: "PermissionRequest", with: "PreToolUse"))
        bad("a session id with a slash", hd + "\n" + body.replacingOccurrences(of: "sess-1", with: "se/ss"))
        bad("a tool name with a control character", hd + "\n" + body.replacingOccurrences(of: "\"Bash\"", with: "\"Ba\\u0007sh\""))
        bad("a tool input that is an array", hd + "\n" + payloadJSON(["hook_event_name": "PermissionRequest", "session_id": "s", "tool_name": "T", "tool_input": [1, 2]]))
        check(Waiting.Ask.Request.parse(Data((hd + "\n" + payloadJSON(["hook_event_name": "PermissionRequest", "session_id": "s", "tool_name": "T"])).utf8))?.toolInput == "{}", "no tool input: an empty object")
        check(Waiting.Ask.Request.parse(Data((hd + "\n").utf8 + Data(repeating: 0x20, count: Waiting.Ask.Request.maxFile))) == nil, "a file over the cap is refused")
    } else { check(false, "value: no request") }
    h.signal(SIGTERM); _ = h.finish(5); c.signal(SIGKILL)
}

// ============ 5. the listener: the heartbeat, the requests, the answers, the ends ============
do {
    let dir = home + "/listener-1"
    try? fm.removeItem(atPath: dir)
    let l = Waiting.Ask.Listener(folder: dir)
    check(l.prepare() && mode(dir) == 0o700 && ["req", "ans", "end"].allSatisfy { mode(dir + "/" + $0) == 0o700 }, "prepared: the folder and req, ans, end owner only")
    // a link or a file in the way of a part is replaced by a real folder
    try? fm.removeItem(atPath: dir + "/req"); mkdir(home + "/elsewhere"); try? fm.createSymbolicLink(atPath: dir + "/req", withDestinationPath: home + "/elsewhere")
    try? fm.removeItem(atPath: dir + "/ans"); write(dir + "/ans", "a file")
    check(l.prepare() && mode(dir + "/req") == 0o700 && mode(dir + "/ans") == 0o700 && !exists(home + "/elsewhere/x"), "a link and a file in the way: made real folders again")
    var isLink = stat(); lstat(dir + "/req", &isLink); check((isLink.st_mode & S_IFMT) == S_IFDIR, "req is a folder, not the link")
    try? fm.setAttributes([.posixPermissions: 0o777], ofItemAtPath: dir)
    check(l.prepare() && mode(dir) == 0o700, "a folder left open is closed")

    // start: the heartbeat is this process's, owner only; a feed delivers; stop takes it away
    let q = DispatchQueue(label: "check-feed")
    var updates: [Waiting.Ask.Update] = []
    let feedLock = NSLock()
    func feed() -> [Waiting.Ask.Update] { feedLock.lock(); defer { feedLock.unlock() }; return updates }
    check(l.start(every: 0.05, queue: q, onChange: { u in feedLock.lock(); updates.append(u); feedLock.unlock() }), "started")
    check(text(dir + "/heartbeat") == "\(getpid())\n" && mode(dir + "/heartbeat") == 0o600, "the heartbeat holds this pid, owner only")
    pause(0.3)
    check(feed().count == 1 && feed()[0].requests.isEmpty, "the feed tells once about nothing, then stays quiet while nothing changes: \(feed().count)")

    // the heartbeat is renewed by itself
    setAge(dir + "/heartbeat", secondsAgo: 3600)
    let renewed = { () -> Bool in
        let end = now() + 6
        while now() < end { if let m = (try? fm.attributesOfItem(atPath: dir + "/heartbeat"))?[.modificationDate] as? Date, now() - m.timeIntervalSince1970 < 5 { return true }; pause(0.1) }
        return false
    }()
    check(renewed, "the heartbeat's time is renewed within a few seconds")

    // a request, end to end: the helper asks, the listener sees it, the app answers, the helper delivers
    let c = fakeClaude()
    let h = Proc(helper, [dir, home + "/cf-none", "20"], input: perm(), env: ["CLAUDE_PID": String(c.pid)])
    var req: Waiting.Ask.Request?
    do { let end = now() + 6; while now() < end, req == nil { req = feed().last?.requests.first; pause(0.05) } }
    check(req?.session == "sess-1" && req?.tool == "Bash" && req?.claudePid == c.pid && feed().last?.requests.count == 1, "the feed shows the request")
    check(!l.answer(id: "nope", .allow) && !l.answer(id: "../../etc/passwd", .allow) && !l.answer(id: "", .allow), "an unknown or unsafe id is refused")
    check(names(dir + "/ans").isEmpty, "…and writes nothing")
    if let id = req?.id {
        check(l.answer(id: id, .allow), "answered")
        check(!l.answer(id: id, .deny), "a second answer finds the name taken")
        let r = h.finish(5)
        check(r?.out == allowJSON, "the helper delivered the first answer: allow (\(r?.out ?? "running"))")
        var gotEnd: Waiting.Ask.Ended?
        do { let end = now() + 6; while now() < end, gotEnd == nil { gotEnd = feed().flatMap(\.ended).first; pause(0.05) } }
        check(gotEnd == Waiting.Ask.Ended(id: id, end: .answered), "the feed says it ended, answered: \(String(describing: gotEnd))")
        check(feed().last?.requests.isEmpty == true && names(dir + "/end").isEmpty && names(dir + "/req").isEmpty && names(dir + "/ans").isEmpty, "nothing left in the folder, no request listed")
        check(!l.answer(id: id, .allow), "an ended request takes no answer")
    }
    c.signal(SIGKILL)
    l.stop()
    check(!exists(dir + "/heartbeat"), "stop: the heartbeat is gone: nobody listens")
    let after = feed().count; pause(0.3)
    check(feed().count == after, "stop: the feed is quiet")
    // another process's heartbeat isn't taken away
    write(dir + "/heartbeat", "1\n"); l.stop()
    check(text(dir + "/heartbeat") == "1\n", "stop leaves a heartbeat that isn't this process's")
}

do {
    // poll without a timer: every end, a helper that died, a request that vanished, sweeps
    let dir = home + "/listener-2"
    try? fm.removeItem(atPath: dir)
    var clock = Date()
    var living = Set<Int32>([4001, 4002, 4003, 4004])
    let l = Waiting.Ask.Listener(folder: dir, alive: { living.contains($0) || $0 == getpid() }, now: { clock })
    _ = l.prepare()
    func put(_ id: String, helper: Int32 = 4001, claude: Int32 = 5001, cap: Int = 120, time: Date? = nil) {
        let ms = Int64((time ?? clock).timeIntervalSince1970 * 1000)
        let body = "a1\t\(id)\t\(ms)\t\(helper)\t\(claude)\tttys001\t\(cap)\n" + payloadJSON(["hook_event_name": "PermissionRequest", "session_id": "s-\(id)", "tool_name": "Edit", "cwd": "/a/b/", "tool_input": ["file_path": "/a/b/c.txt"]])
        write(dir + "/req/" + id, body)
    }
    put("r1", helper: 4001); put("r2", helper: 4002, time: clock.addingTimeInterval(1)); put("r3", helper: 4003, time: clock.addingTimeInterval(2))
    var u = l.poll()
    check(u.requests.map(\.id) == ["r1", "r2", "r3"] && u.ended.isEmpty, "three pending, the oldest first")
    check(u.requests[0].folder == "b" && u.requests[0].toolInputObject?["file_path"] as? String == "/a/b/c.txt", "a folder's last name, the input")
    check(l.poll() == u, "the same look again: the same update")
    // each end word, read once and taken away
    write(dir + "/end/r1", "elsewhere\n"); write(dir + "/end/r2", "timeout\n"); write(dir + "/end/r3", "ignored\n"); write(dir + "/end/r9", "answered\n"); write(dir + "/end/rA", "nonsense\n")
    u = l.poll()
    check(Set(u.ended.map { "\($0.id):\($0.end.rawValue)" }) == ["r1:elsewhere", "r2:timeout", "r3:ignored", "r9:answered", "rA:gone"] && u.requests.isEmpty, "every end word read; an unknown word is gone: \(u.ended)")
    check(names(dir + "/end").isEmpty && l.poll().ended.isEmpty, "each end is told once, and the marks are taken away")
    check(Waiting.Ask.End.timedOut.rawValue == "timeout" && Waiting.Ask.End.allCases.count == 5, "the five end words")
    // a request whose helper died without a word
    put("d1", helper: 4004)
    check(l.poll().requests.map(\.id) == ["d1"], "pending")
    living.remove(4004)
    u = l.poll()
    check(u.ended == [Waiting.Ask.Ended(id: "d1", end: .gone)] && u.requests.isEmpty && !exists(dir + "/req/d1"), "a helper that died (SIGKILL): gone, its file removed")
    // a helper that is just finishing: its end mark first, so the dead helper doesn't read as gone
    put("d2", helper: 4004); write(dir + "/end/d2", "answered\n")
    u = l.poll()
    check(u.ended == [Waiting.Ask.Ended(id: "d2", end: .answered)], "a request whose helper is gone but whose end mark is there ends as the mark says, not gone")
    // a request that vanished with no word
    living.insert(4004); put("v1", helper: 4004)
    _ = l.poll(); try? fm.removeItem(atPath: dir + "/req/v1")
    u = l.poll()
    check(u.ended == [Waiting.Ask.Ended(id: "v1", end: .gone)], "a request that vanished with no word: gone")
    // past its cap by 30 s
    put("e1", helper: 4004, cap: 10); _ = l.poll()
    clock = clock.addingTimeInterval(41)
    u = l.poll()
    check(u.ended == [Waiting.Ask.Ended(id: "e1", end: .gone)] && !exists(dir + "/req/e1"), "a request 30 s past its cap: gone, removed")
    // malformed, odd names, sweeps
    write(dir + "/req/bad1", "garbage"); write(dir + "/req/bad name", "x"); write(dir + "/req/.t-old", "x"); write(dir + "/req/.t-new", "x")
    write(dir + "/ans/old-answer", "allow\n"); write(dir + "/ans/.a-old", "x"); write(dir + "/end/.t-old", "x"); write(dir + "/end/bad name", "x")
    _ = l.poll()
    check(exists(dir + "/req/bad1") && exists(dir + "/req/.t-new"), "a young unreadable file is left a while")
    for p in ["/req/bad1", "/req/bad name", "/req/.t-old", "/ans/old-answer", "/ans/.a-old", "/end/.t-old", "/end/bad name"] { setAge(dir + p, secondsAgo: 3600) }
    clock = Date()
    u = l.poll()
    check(u.requests.isEmpty && ["/req/bad1", "/req/bad name", "/req/.t-old", "/ans/old-answer", "/ans/.a-old", "/end/.t-old", "/end/bad name"].allSatisfy { !exists(dir + $0) } && exists(dir + "/req/.t-new"),
          "old leftovers swept, a young temp file left")
    // answering: only a pending request whose helper lives
    put("a1", helper: 4001); _ = l.poll()
    check(l.answer(id: "a1", .deny) && text(dir + "/ans/a1") == "deny\n" && mode(dir + "/ans/a1") == 0o600 && !l.answer(id: "a1", .allow), "answer writes deny, owner only, once")
    check(names(dir + "/ans") == ["a1"], "no temp file left")
    living.remove(4001)
    put("a2", helper: 4001); _ = l.poll()
    check(!l.answer(id: "a2", .allow), "a request whose helper is gone takes no answer")
}

for p in Proc.all where p.running { kill(p.pid, SIGKILL) }   // only what this suite started, by pid
print("ask: \(passed) passed, \(failed) failed")
exit(failed == 0 ? 0 : 1)
