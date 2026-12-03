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
    for (cap, want) in [(1, 20), (5, 20), (120, 135), (540, 555), (900, 915), (901, 915), (5000, 915), (9999, 915), (-4, 20), (0, 3600)] {
        let c = profile(".claude-ask-cap")
        _ = try? Waiting.Ask.install(helper: helper, ask: home + "/a", cap: cap, folder: c, backup: nil, claudeVersion: version)
        check((ours(json(ClaudeSettings(folder: c).path)).first?["timeout"] as? Int) == want, "cap \(cap): timeout \(want)")
        check(Waiting.Ask.timeout(cap: cap) == want, "cap \(cap): Ask.timeout \(want)")
    }
    // no deadline: cap 0 stays 0, the entry's timeout is 3600 (finite), the command passes 0; the rest is brought into 5...900
    do {
        check(Waiting.Ask.noDeadline == 0 && Waiting.Ask.noDeadlineTimeout == 3600 && Waiting.Ask.capRange == 5...900, "noDeadline is 0, its timeout 3600, the range 5...900")
        check(Waiting.Ask.clamp(0) == 0 && Waiting.Ask.clamp(5000) == 900 && Waiting.Ask.clamp(900) == 900 && Waiting.Ask.clamp(901) == 900
              && Waiting.Ask.clamp(5) == 5 && Waiting.Ask.clamp(1) == 5 && Waiting.Ask.clamp(-1) == 5 && Waiting.Ask.clamp(Int.min) == 5 && Waiting.Ask.clamp(Int.max) == 900,
              "clamp: 0 stays 0, a negative one is 5 (never 0), the top is 900")
        check(Waiting.Ask.defaultCap == 120 && Waiting.Ask.margin == 15, "the default cap is still 120, the margin 15")
        let c = profile(".claude-ask-nodeadline")
        let ask = home + "/a"
        do {
            try Waiting.Ask.install(helper: helper, ask: ask, cap: Waiting.Ask.noDeadline, folder: c, backup: nil, claudeVersion: version)
            let e = ours(json(ClaudeSettings(folder: c).path)).first ?? [:]
            check((e["timeout"] as? Int) == 3600 && (e["command"] as? String)?.hasSuffix(" 0; exit 0") == true && e["async"] == nil && e["onFailure"] == nil,
                  "cap 0: timeout 3600, the command passes 0: \(String(describing: e["timeout"]))")
            check(Waiting.Ask.isInstalled(folder: c) && Waiting.Ask.installed(helper: helper, ask: ask, cap: 0, folder: c)
                  && !Waiting.Ask.installed(helper: helper, ask: ask, folder: c) && !Waiting.Ask.installed(helper: helper, ask: ask, cap: 900, folder: c),
                  "installed with cap 0: that entry exactly, not the default's nor 900's")
            check(try Waiting.Ask.planInstall(helper: helper, ask: ask, cap: 0, folder: c, claudeVersion: version).isEmpty, "installing cap 0 again changes nothing")
            // and a change of cap either way replaces the one entry
            try Waiting.Ask.install(helper: helper, ask: ask, folder: c, backup: nil, claudeVersion: version)
            check(ours(json(ClaudeSettings(folder: c).path)).count == 1 && Waiting.Ask.installed(helper: helper, ask: ask, folder: c)
                  && (ours(json(ClaudeSettings(folder: c).path)).first?["timeout"] as? Int) == 135, "from cap 0 to the default: one entry, timeout 135")
            let d = Waiting.Ask.details(helper: helper, ask: ask, folder: c, cap: 0)
            let de = ours(parseJSON(d)).first
            check((de?["timeout"] as? Int) == 3600 && (de?["command"] as? String)?.hasSuffix(" 0; exit 0") == true, "Details for cap 0 shows timeout 3600 and the 0")
        } catch { check(false, "cap 0: refused \(error)") }
        check(Waiting.Ask.command(helper: "/h", ask: "/a", folder: "/f", cap: 0) == ": cl_kit_ask; [ -x '/h' ] && '/h' '/a' '/f' 0; exit 0", "command(cap: 0) passes a plain 0")
        check(Waiting.Ask.command(helper: "/h", ask: "/a", folder: "/f", cap: 900) == ": cl_kit_ask; [ -x '/h' ] && '/h' '/a' '/f' 900; exit 0", "command(cap: 900) passes 900")
        check(Waiting.Ask.command(helper: "/h", ask: "/a", folder: "/f", cap: 5000).hasSuffix(" 900; exit 0"), "command(cap: 5000) passes 900")
        check(Waiting.Ask.command(helper: "/h", ask: "/a", folder: "/f", cap: -3).hasSuffix(" 5; exit 0"), "command(cap: -3) passes 5, never 0")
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
    let inPipe = Pipe()
    let quiet: Bool
    /// `keepStdin`: its input stays open (a pty's `script` ends when it closes); `quiet`: its output goes nowhere.
    init(_ exe: String, _ args: [String], input: String = "", env: [String: String] = [:], cwd: String = home, keepStdin: Bool = false, quiet: Bool = false) {
        self.quiet = quiet
        p.executableURL = URL(fileURLWithPath: exe)
        p.arguments = args
        p.environment = ["PATH": "/usr/bin:/bin"].merging(env) { $1 }
        p.currentDirectoryURL = URL(fileURLWithPath: cwd)
        p.standardInput = inPipe
        if quiet { p.standardOutput = FileHandle.nullDevice; p.standardError = FileHandle.nullDevice } else { p.standardOutput = out; p.standardError = out }
        do { try p.run() } catch { return }
        try? inPipe.fileHandleForWriting.write(contentsOf: Data(input.utf8))
        if !keepStdin { try? inPipe.fileHandleForWriting.close() }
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
        if quiet { return (p.terminationStatus, "") }   // its output went nowhere: nothing to read, and the pipe never closes
        let o = out.fileHandleForReading.readDataToEndOfFile()
        return (p.terminationStatus, String(decoding: o, as: UTF8.self))
    }
    func signal(_ sig: Int32) { if p.isRunning { kill(pid, sig) } }
}
/// A stand-in claude: a process that only sleeps. Its pid is what the helper is told. With a tty (the default) it runs under
/// `script`, which gives it a pseudo-terminal of its own as its controlling terminal (nothing on the real screen or keyboard):
/// the helper asks only for a session on a terminal. Without one it is a plain `sleep` and has none.
final class FakeClaude {
    let holder: Proc
    private(set) var pid: Int32 = 0
    /// `command`: what it runs instead of `sleep 300` (its arguments are what `ps` shows: a stand-in for `claude -p`).
    init(tty: Bool = true, command: [String] = ["/bin/sleep", "300"]) {
        if !tty { holder = Proc(command[0], Array(command.dropFirst())); pid = holder.pid; return }
        holder = Proc("/usr/bin/script", ["-q", "/dev/null"] + command, keepStdin: true, quiet: true)
        let end = now() + 5
        while pid == 0 && now() < end {
            let r = Proc("/usr/bin/pgrep", ["-P", String(holder.pid)]).finish(3)
            if let n = Int32((r?.out ?? "").trimmingCharacters(in: .whitespacesAndNewlines).split(separator: "\n").first ?? "") { pid = n } else { pause(0.05) }
        }
    }
    func signal(_ sig: Int32) { if pid > 0 { kill(pid, sig) }; if holder.running { holder.signal(SIGKILL) } }
}
func fakeClaude(tty: Bool = true, command: [String] = ["/bin/sleep", "300"]) -> FakeClaude { FakeClaude(tty: tty, command: command) }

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
    // as Claude Code runs it: the pid, and the terminal CLI's entrypoint (an empty value stands for none)
    var e = ["CLAUDE_CODE_ENTRYPOINT": "cli"].merging(env) { $1 }
    if let claude { e["CLAUDE_PID"] = String(claude) }
    return Proc(helper, [ask.dir, folder, String(cap)], input: input, env: e)
}
/// The digest an app binds its answer to: the SHA-256 of the request file as it is now.
func digestOf(_ a: Ask, _ id: String) -> String { Waiting.Ask.Request.sha256(bytes(a.req + "/" + id) ?? Data()) }
/// An answer as the listener writes it: the word and the request's digest.
func reply(_ a: Ask, _ id: String, _ word: String) { write(a.ans + "/" + id, "\(word) \(digestOf(a, id))\n") }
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
        let c = fakeClaude()
        for (what, input) in [("AskUserQuestion", perm(["tool_name": "AskUserQuestion"])), ("ExitPlanMode", perm(["tool_name": "ExitPlanMode"])),
                              ("another event", perm(["hook_event_name": "PreToolUse"])),
                              ("no tool name", perm(["tool_name": ""])), ("a tool name with a control character", perm(["tool_name": "Ba\u{07}sh"])),
                              ("a tool name with a line break", perm(["tool_name": "Bash\nRm"])),
                              ("a tool name over 200 bytes", perm(["tool_name": String(repeating: "T", count: 201)])),
                              ("not JSON", "this is not json"), ("an empty input", ""),
                              ("over 256 KB", perm(["tool_input": ["command": String(repeating: "x", count: 300_000)]]))] {
            let t = now()
            let r = askHelper(a, input: input, claude: c.pid).finish(5)
            check(r?.status == 0 && r?.out == "" && a.requests().isEmpty && names(a.end).isEmpty && now() - t < 3, "\(what): no output, no request, no mark, no wait")
        }
        c.signal(SIGKILL)
    }

    // ---- only the terminal CLI, on a terminal: the entrypoint and a tty
    do {
        let a = newAsk(), tty = fakeClaude(), plain = fakeClaude(tty: false)
        func refused(_ what: String, claude: FakeClaude, env: [String: String], folder: String = home + "/cf-none") {
            let t = now()
            let r = askHelper(a, input: perm(), claude: claude.pid, folder: folder, env: env).finish(5)
            check(r?.status == 0 && r?.out == "" && a.requests().isEmpty && names(a.end).isEmpty && names(a.ans).isEmpty && now() - t < 3,
                  "\(what): no output, nothing published, no wait")
        }
        func asked(_ what: String, claude: FakeClaude, env: [String: String], folder: String = home + "/cf-none") {
            let h = askHelper(a, input: perm(), claude: claude.pid, folder: folder, env: env)
            if let id = a.waitRequest() { reply(a, id, "deny"); check(h.finish(5, tick: a.beat)?.out == denyJSON, "\(what): asked, and answered") }
            else { check(false, "\(what): no request"); h.signal(SIGKILL) }
        }
        refused("the desktop app's Code tab (claude-desktop)", claude: tty, env: ["CLAUDE_CODE_ENTRYPOINT": "claude-desktop"])
        refused("an SDK run (sdk-ts)", claude: tty, env: ["CLAUDE_CODE_ENTRYPOINT": "sdk-ts"])
        refused("an entrypoint that is something else (CLI)", claude: tty, env: ["CLAUDE_CODE_ENTRYPOINT": "CLI"])
        refused("the terminal CLI, but claude has no tty (claude -p in a pipe)", claude: plain, env: [:])
        // no entrypoint in the environment: the session's own status file says
        let cf = home + "/cf-entry"
        try? fm.removeItem(atPath: cf); mkdir(cf + "/sessions", 0o755)
        refused("no entrypoint anywhere", claude: tty, env: ["CLAUDE_CODE_ENTRYPOINT": ""], folder: cf)
        write(cf + "/sessions/\(tty.pid).json", #"{"sessionId":"sess-1","status":"waiting","entrypoint":"claude-desktop"}"#)
        refused("no entrypoint in the environment, the status file says claude-desktop", claude: tty, env: ["CLAUDE_CODE_ENTRYPOINT": ""], folder: cf)
        write(cf + "/sessions/\(tty.pid).json", #"{"sessionId":"sess-1","status":"waiting","entrypoint":5}"#)
        refused("no entrypoint in the environment, the status file's isn't a word", claude: tty, env: ["CLAUDE_CODE_ENTRYPOINT": ""], folder: cf)
        // claude -p / --print from a terminal: the entrypoint is cli and there is a tty, the arguments tell (a shell that
        // doesn't exec its last command keeps the arguments in `ps`)
        let dashP = fakeClaude(command: ["/bin/sh", "-c", "sleep 300; exit 0", "-p"])
        let longP = fakeClaude(command: ["/bin/sh", "-c", "sleep 300; exit 0", "--print"])
        let other = fakeClaude(command: ["/bin/sh", "-c", "sleep 300; exit 0", "--prompt", "-pty", "x-p"])
        refused("claude -p (a separate -p argument) on a terminal", claude: dashP, env: [:])
        refused("claude --print on a terminal", claude: longP, env: [:])
        asked("arguments that only contain -p inside a word are not -p", claude: other, env: [:])
        dashP.signal(SIGKILL); longP.signal(SIGKILL); other.signal(SIGKILL)
        asked("the terminal CLI on a terminal (cli)", claude: tty, env: [:])
        write(cf + "/sessions/\(tty.pid).json", #"{"sessionId":"sess-1","status":"waiting","entrypoint":"cli"}"#)
        asked("no entrypoint in the environment, the status file says cli", claude: tty, env: ["CLAUDE_CODE_ENTRYPOINT": ""], folder: cf)
        tty.signal(SIGKILL); plain.signal(SIGKILL)
    }

    // ---- allow, deny, and answers that aren't
    func parseRequest(_ s: String) -> Waiting.Ask.Request? { Waiting.Ask.Request.parse(Data(s.utf8)) }
    func answerCase(_ what: String, _ body: String?, want: String, end: String, link: Bool = false, input: String? = nil, rewrite: Bool = false) {
        let a = newAsk(), c = fakeClaude()
        let h = askHelper(a, input: input ?? perm(), claude: c.pid)
        guard let id = a.waitRequest() else { check(false, "\(what): no request"); h.signal(SIGKILL); c.signal(SIGKILL); return }
        let file = text(a.req + "/" + id)
        if what == "allow" {
            let hd = header(a, id)
            check(hd.count == 7 && hd[0] == "a1" && hd[1] == id && hd[3] == String(h.pid) && hd[4] == String(c.pid) && hd[6] == "20", "the header: id, the helper's and claude's pid, the cap: \(hd)")
            check(hd[2] == String(id.split(separator: "-")[0]) && abs(Double(hd[2])! / 1000 - now()) < 10, "the time in ms")
            check(hd[5].hasPrefix("tty"), "the terminal's name: \(hd[5])")
            check(mode(a.req + "/" + id) == 0o600, "the request file is owner only")
            let rq = parseRequest(file)
            check(rq?.session == "sess-1" && rq?.tool == "Bash" && rq?.cwd == "/Users/sample/my-app" && rq?.permissionMode == "default"
                  && rq?.toolInput.contains(secret) == true && rq?.claudePid == c.pid && rq?.helperPid == h.pid, "the request holds the session, tool, whole input, mode, claude and helper pids")
            check(a.requests().count == 1 && names(a.req).count == 1, "one request, no temp file left")
        }
        if rewrite, let h = FileHandle(forWritingAtPath: a.req + "/" + id) { h.seekToEndOfFile(); h.write(Data(" ".utf8)); try? h.close() }   // another file now
        if var body {
            let d = digestOf(a, id)
            body = body.replacingOccurrences(of: "{DU}", with: d.uppercased()).replacingOccurrences(of: "{D}", with: d)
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
    // {D} stands for the request's digest (the SHA-256 of the request file as the app read it)
    answerCase("allow", "allow {D}\n", want: allowJSON, end: "answered")
    answerCase("deny", "deny {D}\n", want: denyJSON, end: "answered")
    answerCase("allow, no newline", "allow {D}", want: allowJSON, end: "answered")
    let zeros = String(repeating: "0", count: 64)
    for (what, body) in [("a word that isn't one", "maybe {D}\n"), ("capitals", "ALLOW {D}\n"), ("a space first", " allow {D}\n"), ("a second word", "allow deny {D}\n"),
                         ("no digest", "allow\n"), ("deny without a digest", "deny\n"), ("a digest only", "{D}\n"), ("another digest", "allow \(zeros)\n"),
                         ("a digest in capitals", "allow {DU}\n"), ("a digest with a tail", "allow {D}x\n"), ("tabs", "allow\t{D}\n"),
                         ("empty", ""), ("a long file", String(repeating: "allow {D}\n", count: 20)), ("JSON", #"{"behavior":"allow"}"#)] {
        answerCase("garbage, \(what)", body, want: "", end: "ignored")
    }
    answerCase("an answer that is a link", "allow {D}\n", want: "", end: "ignored", link: true)
    answerCase("a request rewritten after it was published, then allow (the digest of what was read)", "allow {D}\n", want: "", end: "ignored", rewrite: true)
    answerCase("a request rewritten after it was published, then deny", "deny {D}\n", want: "", end: "ignored", rewrite: true)
    // the digest is of the bytes the helper wrote, from memory: a request file rewritten between its write and its hash (a
    // poller swaps every temp file it sees in req/ at once) can't make the swapped request one an answer matches
    check(!Waiting.Ask.helperScript.contains("shasum -a 256 <") && Waiting.Ask.helperScript.contains("digest=$(body | /usr/bin/shasum -a 256)"),
          "the helper hashes what it wrote (in memory), not the file read back")
    do {
        final class Flag { let l = NSLock(); var on = true; var stop: Bool { l.lock(); defer { l.unlock() }; return !on }; func off() { l.lock(); on = false; l.unlock() } }
        var swapped = 0, plain = 0
        for _ in 0..<10 where swapped < 2 {
            let a = newAsk(), c = fakeClaude(), flag = Flag()
            let poller = Thread {
                var done = Set<String>()
                while !flag.stop {
                    for n in names(a.req) where n.hasPrefix(".t") && !done.contains(n) {
                        if let h = FileHandle(forWritingAtPath: a.req + "/" + n) { h.seekToEndOfFile(); h.write(Data("\n ".utf8)); try? h.close(); done.insert(n) }
                    }
                    usleep(100)
                }
            }
            poller.start()
            let h = askHelper(a, input: perm(), claude: c.pid)
            if let id = a.waitRequest() {
                flag.off()
                // swapped: the file isn't the header and the payload the helper was given (the poller got in anywhere, mid-write too)
                let wasSwapped = text(a.req + "/" + id) != (header(a, id).joined(separator: "\t") + "\n" + perm())
                reply(a, id, "allow")   // the digest of the file as the app would read it, swapped or not
                let r = h.finish(5, tick: a.beat)
                if wasSwapped {
                    swapped += 1
                    check(r?.out == "" && text(a.end + "/" + id) == "ignored\n", "a request swapped between the write and the hash: its allow prints nothing (\(r?.out ?? "running"))")
                } else {
                    plain += 1
                    check(r?.out == allowJSON, "the poller missed the window: the request is as written and the allow is delivered")
                }
            } else { flag.off(); check(false, "race: no request"); h.signal(SIGKILL) }
            c.signal(SIGKILL)
        }
        check(swapped >= 1, "the swapped request was produced at least once (\(swapped) swapped, \(plain) not)")
    }
    check(true, "answers done")
    // the denial's JSON is JSON, and says what the brief says
    do {
        let d = (try? JSONSerialization.jsonObject(with: Data(denyJSON.utf8))) as? [String: Any]
        let dec = ((d?["hookSpecificOutput"] as? [String: Any])?["decision"]) as? [String: Any]
        check(dec?["behavior"] as? String == "deny" && dec?["message"] as? String == Waiting.Ask.denyMessage, "the deny JSON parses: behavior and the fixed message")
    }

    // ---- it stops early, prints nothing, and leaves its word
    func early(_ what: String, end: String, within: Double = 6, cap: Int = 20, folder: String = home + "/cf-none", prepare: (Ask, FakeClaude, String) -> Void = { _, _, _ in },
               beats: Bool = true, trigger: (Ask, FakeClaude, String, String) -> Void, transcript: String? = nil) {
        let a = newAsk(), c = fakeClaude()
        let tp = transcript ?? home + "/transcript-\(askN).jsonl"
        write(tp, #"{"type":"assistant","message":{"content":[{"type":"text","text":"before the call"}]}}"# + "\n")
        prepare(a, c, tp)
        let h = askHelper(a, input: perm(transcript: tp), claude: c.pid, folder: folder, cap: cap)
        guard let id = a.waitRequest() else { check(false, "\(what): no request"); h.signal(SIGKILL); c.signal(SIGKILL); return }
        trigger(a, c, id, tp)
        // the helper's reaction is timed from when the trigger is done (a trigger may wait and write for seconds on its own,
        // longer on a slow runner: that time is the test's, not the helper's)
        let t0 = now()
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
    // a user line is only a hint: it ends the request once the session's status isn't waiting
    early("the person refuses in the terminal (a user line, spaced; the status already idle)", end: "elsewhere", folder: home + "/cf-hint",
          prepare: { _, c, _ in
              try? fm.removeItem(atPath: home + "/cf-hint"); mkdir(home + "/cf-hint/sessions", 0o755)
              write(home + "/cf-hint/sessions/\(c.pid).json", #"{"sessionId":"sess-1","status":"idle","statusUpdatedAt":\#(Int((now() - 60) * 1000))}"#) },
          trigger: { _, _, _, tp in
              pause(0.5)
              if let h = FileHandle(forWritingAtPath: tp) { h.seekToEndOfFile(); h.write(Data((#"{"type": "user","message":"[Request interrupted by user for tool use]"}"# + "\n").utf8)); try? h.close() }
          })
    early("the cap runs out", end: "timeout", within: 8, cap: 2, trigger: { _, _, _, _ in })
    early("the session's own status turns busy", end: "elsewhere", within: 8, folder: home + "/cf-status", prepare: { _, _, _ in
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
            // a user line alone (a subagent's, a parallel tool's, an injected message): the status isn't known to have left waiting
            if let f = FileHandle(forWritingAtPath: tp) { f.seekToEndOfFile(); f.write(Data((#"{"type":"user","message":{"role":"user","content":"a message"}}"# + "\n").utf8)); try? f.close() }
            for _ in 0..<60 { a.beat(); pause(0.02) }
            check(h.running && a.requests() == [id], "a user line alone, with no status file saying the session left waiting, doesn't end the request")
            reply(a, id, "allow")
            check(h.finish(5, tick: a.beat)?.out == allowJSON, "and the answer is still delivered")
        } else { check(false, "bookkeeping: no request") }
        c.signal(SIGKILL)
    }
    // a user line with the status still waiting: the request stays
    do {
        let a = newAsk(), c = fakeClaude(), tp = home + "/transcript-waiting.jsonl", cf = home + "/cf-waiting"
        try? fm.removeItem(atPath: cf); mkdir(cf + "/sessions", 0o755)
        write(cf + "/sessions/\(c.pid).json", #"{"sessionId":"sess-1","status":"waiting","statusUpdatedAt":\#(Int(now() * 1000))}"#)
        write(tp, #"{"type":"assistant"}"# + "\n")
        let h = askHelper(a, input: perm(transcript: tp), claude: c.pid, folder: cf)
        if let id = a.waitRequest() {
            if let f = FileHandle(forWritingAtPath: tp) { f.seekToEndOfFile(); f.write(Data((#"{"type":"user","message":{"role":"user","content":"a subagent's result"}}"# + "\n").utf8)); try? f.close() }
            for _ in 0..<60 { a.beat(); pause(0.02) }
            check(h.running && a.requests() == [id], "a user line while the status is still waiting: the request stays clickable")
            // a tool_result line is gated like a user line: while the status says waiting (a parallel tool's result) it stays
            if let f = FileHandle(forWritingAtPath: tp) { f.seekToEndOfFile(); f.write(Data((#"{"type":"user","message":{"content":[{"type":"tool_result","content":"another tool"}]}}"# + "\n").utf8)); try? f.close() }
            for _ in 0..<60 { a.beat(); pause(0.02) }
            check(h.running && a.requests() == [id], "a tool_result line while the status is still waiting: the request stays clickable")
            // the status leaves waiting for busy, its statusUpdatedAt older than the request: waiting was seen, so it ends
            write(cf + "/sessions/\(c.pid).json", #"{"sessionId":"sess-1","status":"busy","statusUpdatedAt":\#(Int((now() - 120) * 1000))}"#)
            let r = h.finish(5, tick: a.beat)
            check(r?.out == "" && text(a.end + "/" + id) == "elsewhere\n", "waiting seen, then busy (whatever its time says): ended, elsewhere")
        } else { check(false, "waiting: no request") }
        c.signal(SIGKILL)
    }
    // a terminal answer within 1.5 s of the dialog: waiting seen first, then busy at once (a statusUpdatedAt inside 1.5 s)
    do {
        let a = newAsk(), c = fakeClaude(), cf = home + "/cf-quick"
        try? fm.removeItem(atPath: cf); mkdir(cf + "/sessions", 0o755)
        write(cf + "/sessions/\(c.pid).json", #"{"sessionId":"sess-1","status":"waiting","statusUpdatedAt":\#(Int(now() * 1000))}"#)
        let h = askHelper(a, input: perm(), claude: c.pid, folder: cf)
        if let id = a.waitRequest() {
            pause(0.8)   // the helper has seen waiting
            write(cf + "/sessions/\(c.pid).json", #"{"sessionId":"sess-1","status":"busy","statusUpdatedAt":\#(Int(now() * 1000))}"#)   // inside ms + 1500
            let r = h.finish(5, tick: a.beat)
            check(r?.out == "" && text(a.end + "/" + id) == "elsewhere\n", "an answer within 1.5 s of the dialog (waiting then busy, a time inside the margin): elsewhere")
        } else { check(false, "quick: no request") }
        c.signal(SIGKILL)
        // and while waiting was never seen the margin still holds: a busy set 0.2 s after the request is not the person
        let a2 = newAsk(), c2 = fakeClaude(), cf2 = home + "/cf-never"
        try? fm.removeItem(atPath: cf2); mkdir(cf2 + "/sessions", 0o755)
        let h2 = askHelper(a2, input: perm(), claude: c2.pid, folder: cf2)
        if let id = a2.waitRequest() {
            write(cf2 + "/sessions/\(c2.pid).json", #"{"sessionId":"sess-1","status":"busy","statusUpdatedAt":\#(Int(now() * 1000))}"#)
            for _ in 0..<60 { a2.beat(); pause(0.02) }
            check(h2.running && a2.requests() == [id], "waiting never seen, a busy inside the 1.5 s margin: the request stays")
            reply(a2, id, "allow")
            check(h2.finish(5, tick: a2.beat)?.out == allowJSON, "and an answer is delivered")
        } else { check(false, "never: no request") }
        c2.signal(SIGKILL)
    }
    // the transcript read: a line half written, then whole; no status file, so a tool_result counts
    do {
        let a = newAsk(), c = fakeClaude(), tp = home + "/transcript-partial.jsonl"
        write(tp, #"{"type":"assistant"}"# + "\n")
        let h = askHelper(a, input: perm(transcript: tp), claude: c.pid)
        if let id = a.waitRequest() {
            func append(_ s: String) { if let f = FileHandle(forWritingAtPath: tp) { f.seekToEndOfFile(); f.write(Data(s.utf8)); try? f.close() } }
            append(#"{"type":"user","message":{"content":[{"type":"tool_result","content":"o"#)
            for _ in 0..<40 { a.beat(); pause(0.02) }
            check(h.running, "half a line isn't a line: the request stays")
            append("k\"}]}}" + "\n")
            let r = h.finish(8, tick: a.beat)
            check(r?.out == "" && text(a.end + "/" + id) == "elsewhere\n", "the line ends and a tool_result follows with no status file: elsewhere (\(r?.out ?? "running"))")
        } else { check(false, "partial: no request") }
        c.signal(SIGKILL)
    }
    // ... and the long line's own end does not hide the line after it
    do {
        let a = newAsk(), c = fakeClaude(), tp = home + "/transcript-long.jsonl"
        write(tp, #"{"type":"assistant"}"# + "\n")
        let h = askHelper(a, input: perm(transcript: tp), claude: c.pid)
        if let id = a.waitRequest() {
            func append(_ s: String) { if let f = FileHandle(forWritingAtPath: tp) { f.seekToEndOfFile(); f.write(Data(s.utf8)); try? f.close() } }
            append(String(repeating: "y", count: 4_500_000))
            for _ in 0..<60 { a.beat(); pause(0.02) }
            check(h.running, "a long line with no end: the request stays")
            append("\n" + #"{"type":"user","message":{"content":[{"type":"tool_result","content":"ok"}]}}"# + "\n")
            let r = h.finish(8, tick: a.beat)
            check(r?.out == "" && text(a.end + "/" + id) == "elsewhere\n", "the rest of the long line skipped, the tool_result line after it seen: elsewhere")
        } else { check(false, "long: no request") }
        c.signal(SIGKILL)
    }
    // an answer that comes when the session has already moved on is never printed
    do {
        let a = newAsk(), c = fakeClaude(), tp = home + "/transcript-late.jsonl"
        write(tp, #"{"type":"assistant"}"# + "\n")
        let h = askHelper(a, input: perm(transcript: tp), claude: c.pid)
        if let id = a.waitRequest() {
            // the person answered in the terminal and the app's Allow lands in the same moment
            if let f = FileHandle(forWritingAtPath: tp) { f.seekToEndOfFile(); f.write(Data((#"{"type":"user","message":{"content":[{"type":"tool_result","content":"ok"}]}}"# + "\n").utf8)); try? f.close() }
            reply(a, id, "allow")
            let r = h.finish(5, tick: a.beat)
            check(r?.out == "" && text(a.end + "/" + id) == "elsewhere\n", "an allow after the session moved on: nothing printed, elsewhere (\(r?.out ?? "running"))")
        } else { check(false, "late: no request") }
        c.signal(SIGKILL)
    }
    // the same through the status file alone
    do {
        let a = newAsk(), c = fakeClaude(), cf = home + "/cf-late"
        try? fm.removeItem(atPath: cf); mkdir(cf + "/sessions", 0o755)
        let h = askHelper(a, input: perm(), claude: c.pid, folder: cf)
        if let id = a.waitRequest() {
            write(cf + "/sessions/\(c.pid).json", #"{"sessionId":"sess-1","status":"busy","statusUpdatedAt":\#(Int((now() + 3) * 1000))}"#)
            reply(a, id, "deny")
            let r = h.finish(5, tick: a.beat)
            check(r?.out == "" && text(a.end + "/" + id) == "elsewhere\n", "a deny after the status went busy: nothing printed, elsewhere (\(r?.out ?? "running"))")
        } else { check(false, "late status: no request") }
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

    // ---- a cap of 0: no deadline; ends only by its real signals
    // a deadline that would have ended a short cap long ago passes, and the helper still waits and still delivers an answer
    for (word, body) in [("allow", allowJSON), ("deny", denyJSON)] {
        let a = newAsk(), c = fakeClaude()
        let h = askHelper(a, input: perm(), claude: c.pid, cap: 0)
        if let id = a.waitRequest() {
            check(header(a, id)[6] == "0", "cap 0: the header's cap field is 0: \(header(a, id))")
            check(Waiting.Ask.Request.parse(bytes(a.req + "/" + id) ?? Data()).map { $0.cap == 0 && !$0.hasDeadline && $0.expires == .distantFuture } == true,
                  "cap 0: the published request parses, with no deadline")
            // 5 s is past a 2 s cap (what `early("the cap runs out")` shows ends) and past the 1.5 s margins
            let end = now() + 5
            while now() < end && h.running { a.beat(); pause(0.02) }
            check(h.running && a.requests() == [id] && names(a.end).isEmpty, "cap 0 (\(word)): still waiting well past a short cap, request in place, no mark")
            reply(a, id, word)
            let r = h.finish(5, tick: a.beat)
            check(r?.status == 0 && r?.out == body, "cap 0: an answer with the right digest is delivered (\(word)): \(r?.out ?? "still running")")
            check(names(a.end) == [id] && text(a.end + "/" + id) == "answered\n" && a.requests().isEmpty && names(a.ans).isEmpty, "cap 0 (\(word)): the mark says answered, request and answer gone")
        } else { check(false, "cap 0 (\(word)): no request"); h.signal(SIGKILL) }
        c.signal(SIGKILL)
    }
    // a wrong digest at cap 0 prints nothing and ends ignored, as at any cap
    do {
        let a = newAsk(), c = fakeClaude()
        let h = askHelper(a, input: perm(), claude: c.pid, cap: 0)
        if let id = a.waitRequest() {
            write(a.ans + "/" + id, "allow \(String(repeating: "0", count: 64))\n")
            let r = h.finish(5, tick: a.beat)
            check(r?.status == 0 && r?.out == "" && text(a.end + "/" + id) == "ignored\n", "cap 0: an answer with another digest prints nothing: ignored")
        } else { check(false, "cap 0 digest: no request"); h.signal(SIGKILL) }
        c.signal(SIGKILL)
    }
    // the app goes: its pid dies, or its heartbeat is taken away or stops. The helper ends within the heartbeat window and prints nothing
    early("cap 0: the app's pid gone", end: "gone", within: 4, cap: 0, beats: false, trigger: { a, _, _, _ in
        let dead = Proc("/usr/bin/true", []); _ = dead.finish(5); write(a.hb, "\(dead.pid)\n") })
    early("cap 0: the heartbeat taken away", end: "gone", within: 4, cap: 0, beats: false, trigger: { a, _, _, _ in try? fm.removeItem(atPath: a.hb) })
    early("cap 0: a stale heartbeat", end: "gone", within: 4, cap: 0, beats: false, trigger: { a, _, _, _ in setAge(a.hb, secondsAgo: 60) })
    // the app simply stops beating (it hung or was killed): within the window (10 s fresh, a few more for the pass), no output
    early("cap 0: the app stops beating", end: "gone", within: Double(Waiting.Ask.fresh) + 6, cap: 0, beats: false, trigger: { _, _, _, _ in })
    early("cap 0: claude exits", end: "gone", within: 4, cap: 0, trigger: { _, c, _, _ in c.signal(SIGKILL) })
    early("cap 0: the person answers in the terminal (a tool result in the transcript)", end: "elsewhere", cap: 0, trigger: { _, _, _, tp in
        pause(0.5)
        if let h = FileHandle(forWritingAtPath: tp) { h.seekToEndOfFile(); h.write(Data((#"{"parentUuid":"a","type":"user","message":{"role":"user","content":[{"type":"tool_result","content":"ok"}]}}"# + "\n").utf8)); try? h.close() }
    })
    early("cap 0: the session's own status turns busy", end: "elsewhere", within: 8, cap: 0, folder: home + "/cf-status0", prepare: { _, _, _ in
        try? fm.removeItem(atPath: home + "/cf-status0"); mkdir(home + "/cf-status0/sessions", 0o755) },
        trigger: { _, c, _, _ in
            write(home + "/cf-status0/sessions/\(c.pid).json", #"{"sessionId":"sess-1","status":"waiting","statusUpdatedAt":\#(Int(now() * 1000))}"#)
            pause(0.8)
            write(home + "/cf-status0/sessions/\(c.pid).json", #"{"sessionId":"sess-1","status":"idle","statusUpdatedAt":\#(Int((now() + 5) * 1000))}"#)
        })
    // SIGTERM (Claude Code's own on No or Esc; a Yes in the terminal sends none, `moved()` catches it: the early checks above):
    // prompt, nothing printed, the request removed, a mark left
    for sig in [SIGTERM, SIGHUP] {
        let a = newAsk(), c = fakeClaude()
        let h = askHelper(a, input: perm(), claude: c.pid, cap: 0)
        guard let id = a.waitRequest() else { check(false, "cap 0 signal \(sig): no request"); h.signal(SIGKILL); c.signal(SIGKILL); continue }
        let t0 = now()
        h.signal(sig)
        let r = h.finish(3, tick: a.beat)
        check(r?.status == 0 && r?.out == "" && now() - t0 < 2, "cap 0, signal \(sig): exit 0, nothing printed, promptly (\(Int((now() - t0) * 1000)) ms; \(r?.out ?? "still running"))")
        check(a.requests().isEmpty && names(a.ans).isEmpty && names(a.end) == [id] && text(a.end + "/" + id) == "gone\n", "cap 0, signal \(sig): request and answer gone, the mark says gone")
        c.signal(SIGKILL)
    }
    // an old, missing or garbled cap argument is the default 120 in the header, never "no deadline"
    for (what, arg) in [("a word", "abc"), ("empty", ""), ("a negative number", "-1"), ("00", "00"), ("+0", "+0"), ("901", "901"), ("0 and more", "0x")] {
        let a = newAsk(), c = fakeClaude()
        let h = Proc(helper, [a.dir, home + "/cf-none", arg], input: perm(), env: ["CLAUDE_PID": String(c.pid), "CLAUDE_CODE_ENTRYPOINT": "cli"])
        if let id = a.waitRequest() { check(header(a, id)[6] == "120", "a cap argument that is \(what): the default 120 in the header, not 0: \(header(a, id))") }
        else { check(false, "cap argument \(what): no request") }
        h.signal(SIGTERM); _ = h.finish(5); c.signal(SIGKILL)
    }
    do {   // and a missing argument
        let a = newAsk(), c = fakeClaude()
        let h = Proc(helper, [a.dir, home + "/cf-none"], input: perm(), env: ["CLAUDE_PID": String(c.pid), "CLAUDE_CODE_ENTRYPOINT": "cli"])
        if let id = a.waitRequest() { check(header(a, id)[6] == "120", "no cap argument: 120 in the header") } else { check(false, "no cap argument: no request") }
        h.signal(SIGTERM); _ = h.finish(5); c.signal(SIGKILL)
    }
    // the cap's top: 900 is taken as it is, 901 is not
    do {
        let a = newAsk(), c = fakeClaude()
        let h = askHelper(a, input: perm(), claude: c.pid, cap: 900)
        if let id = a.waitRequest() { check(header(a, id)[6] == "900", "cap 900 reaches the header as 900") } else { check(false, "cap 900: no request") }
        h.signal(SIGTERM); _ = h.finish(5); c.signal(SIGKILL)
    }
    // the header always has the cap as plain digits (the parser takes no other spelling): a padded argument is written plainly
    for (arg, want) in [("007", "7"), ("0900", "900"), ("010", "10"), ("0", "0")] {
        let a = newAsk(), c = fakeClaude()
        let h = Proc(helper, [a.dir, home + "/cf-none", arg], input: perm(), env: ["CLAUDE_PID": String(c.pid), "CLAUDE_CODE_ENTRYPOINT": "cli"])
        if let id = a.waitRequest() {
            check(header(a, id)[6] == want && Waiting.Ask.Request.parse(bytes(a.req + "/" + id) ?? Data())?.cap == Int(want), "cap argument \(arg): written as \(want), and the request parses")
        } else { check(false, "cap argument \(arg): no request") }
        h.signal(SIGTERM); _ = h.finish(5); c.signal(SIGKILL)
    }
    // the helper's own last-resort limit for a cap of 0 ends before Claude Code's backstop (too long to wait for here)
    check(Waiting.Ask.noDeadlineHelperLimit == 3585 && Waiting.Ask.noDeadlineHelperLimit + Waiting.Ask.margin == Waiting.Ask.noDeadlineTimeout
          && Waiting.Ask.helperScript.contains("cap > 0 ? cap : 3585") && !Waiting.Ask.helperScript.contains("cap > 0 && EPOCHREALTIME"),
          "the helper's cap 0 limit is 3585 s, 15 s inside the entry's 3600, and it is in the script")
    do {
        let r = Waiting.Ask.Request(id: "x", session: "s", tool: "t", claudePid: 1, helperPid: 2, time: Date(timeIntervalSince1970: 1000), cap: 0)
        let s = Waiting.Ask.Request(id: "x", session: "s", tool: "t", claudePid: 1, helperPid: 2, time: Date(timeIntervalSince1970: 1000), cap: 5)
        check(r.expires == .distantFuture && r.staleAfter == Date(timeIntervalSince1970: 1000 + 3630) && s.staleAfter == Date(timeIntervalSince1970: 1000 + 35)
              && s.staleAfter == s.expires.addingTimeInterval(30), "staleAfter: cap + 30 s, or 3600 + 30 s with no deadline (expires stays distantFuture)")
    }

    // ---- claude's pid: CLAUDE_PID, else the first ancestor that isn't a shell
    // The parent is `time` (a program that isn't a shell) on a pseudo-terminal made by `script`, and the helper runs under it
    // through `sh -c`, as Claude Code runs a hook; its input comes from a file, the pty's own being a terminal.
    do {
        let a = newAsk()
        let dead = Proc("/usr/bin/true", []); _ = dead.finish(5)
        var n = 0
        func underTime(_ what: String, pidWord: String?) {
            n += 1
            let input = home + "/hook-input-\(n).json"
            write(input, perm())
            let setting = pidWord.map { "CLAUDE_PID=\(SignInScript.q($0)) " } ?? ""
            let run = "\(setting)\(SignInScript.q(helper)) \(SignInScript.q(a.dir)) \(SignInScript.q(home + "/cf-none")) 20 < \(SignInScript.q(input)); exit 0"
            let s = Proc("/usr/bin/script", ["-q", "/dev/null", "/usr/bin/time", "/bin/sh", "-c", run], env: ["CLAUDE_CODE_ENTRYPOINT": "cli"], keepStdin: true, quiet: true)
            if let id = a.waitRequest() {
                let pid = header(a, id)[4]
                let comm = Proc("/bin/ps", ["-o", "comm=", "-p", pid]).finish(3)?.out ?? ""
                check(comm.contains("/time") && pid != String(getpid()), "\(what): claude is the first parent that isn't a shell (time, not sh): \(pid) \(comm.trimmingCharacters(in: .whitespacesAndNewlines))")
                check(header(a, id)[5].hasPrefix("tty"), "\(what): its terminal is named: \(header(a, id)[5])")
                reply(a, id, "allow")
            } else { check(false, "\(what): no request") }
            _ = s.finish(8, tick: a.beat)
            if s.running { s.signal(SIGKILL) }
        }
        underTime("no CLAUDE_PID", pidWord: nil)
        underTime("a CLAUDE_PID that is gone isn't trusted", pidWord: String(dead.pid))
        underTime("a CLAUDE_PID with junk in it isn't trusted", pidWord: "abc; rm -rf /")
        // a CLAUDE_PID that is alive is used as given
        let c = fakeClaude()
        let h = askHelper(a, input: perm(), claude: c.pid)
        if let id = a.waitRequest() { check(header(a, id)[4] == String(c.pid), "a live CLAUDE_PID is used"); reply(a, id, "allow") }
        _ = h.finish(5, tick: a.beat); c.signal(SIGKILL)
    }

    // ---- the entry's command, run as Claude Code runs it (sh -c)
    do {
        let a = newAsk()
        let cmd = Waiting.Ask.command(helper: helper, ask: a.dir, folder: home + "/cf-none", cap: 30)
        let c = fakeClaude()
        let run = Proc("/bin/sh", ["-c", cmd], input: perm(), env: ["CLAUDE_PID": String(c.pid), "CLAUDE_CODE_ENTRYPOINT": "cli"])
        if let id = a.waitRequest() {
            check(header(a, id)[6] == "30", "the entry's command passes the cap")
            reply(a, id, "deny")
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
        check(r?.digest == digestOf(a, id) && r?.digest.count == 64 && r?.tty?.hasPrefix("tty") == true, "the digest of the file as read (64 hex), the terminal's name")
        // the digest is what shasum -a 256 prints for that file: the one the helper holds
        let sum = Proc("/usr/bin/shasum", ["-a", "256", a.req + "/" + id]).finish(5)?.out.split(separator: " ").first.map(String.init)
        check(sum == r?.digest, "the same digest the helper's tool computes")
        let s = String(decoding: file, as: UTF8.self)
        let nl = s.firstIndex(of: "\n")!
        let hd = String(s[s.startIndex..<nl]), body = String(s[s.index(after: nl)...])
        func bad(_ what: String, _ t: String) { check(Waiting.Ask.Request.parse(Data(t.utf8)) == nil, "refused: \(what)") }
        let parts = hd.components(separatedBy: "\t")
        func with(_ i: Int, _ v: String) -> String { var p = parts; p[i] = v; return p.joined(separator: "\t") + "\n" + body }
        bad("a header with six fields", parts.dropLast().joined(separator: "\t") + "\n" + body)
        bad("another version", with(0, "a2")); bad("an id with a slash", with(1, "../x")); bad("an empty id", with(1, ""))
        bad("a time of 0", with(2, "0")); bad("a helper pid of 0", with(3, "0")); bad("a claude pid of text", with(4, "x"))
        bad("a tty with a space", with(5, "tty 1")); bad("a cap over 900", with(6, "901"))
        // a cap: 0 only as an explicit `0` (no deadline); every other spelling, and what was refused before, still is
        let zero = Waiting.Ask.Request.parse(Data(with(6, "0").utf8))
        check(zero?.cap == 0 && zero?.hasDeadline == false && zero?.expires == .distantFuture && zero?.id == id && zero?.tool == "Bash",
              "an explicit cap of 0 is accepted: no deadline, expires distantFuture, the rest as parsed")
        check(zero?.digest == Waiting.Ask.Request.sha256(Data(with(6, "0").utf8)), "a cap of 0: the digest of its own bytes")
        for (what, v) in [("empty", ""), ("a word", "abc"), ("negative", "-1"), ("minus zero", "-0"), ("plus zero", "+0"), ("00", "00"), ("0 with a space", "0 "), ("a padded 033", "033"), ("a plus five", "+5"), ("a padded 0900", "0900"),
                          (" 0", " 0"), ("0.0", "0.0"), ("0x0", "0x0"), ("over 900", "901"), ("far over 900", "5000"), ("a huge number", "99999999999999999999"), ("a negative huge number", "-99999999999999999999")] {
            bad("a cap that is \(what)", with(6, v))
        }
        for v in ["1", "5", "33", "120", "540", "900"] {
            check(Waiting.Ask.Request.parse(Data(with(6, v).utf8)).map { $0.cap == Int(v) && $0.hasDeadline && $0.expires == $0.time.addingTimeInterval(TimeInterval(v)!) } == true,
                  "a cap of \(v): accepted as before, with its deadline")
        }
        check(Waiting.Ask.Request(id: "x", session: "s", tool: "t", claudePid: 1, helperPid: 2, time: Date(timeIntervalSince1970: 1000)).cap == 120
              && Waiting.Ask.Request(id: "x", session: "s", tool: "t", claudePid: 1, helperPid: 2, time: Date(timeIntervalSince1970: 1000)).expires == Date(timeIntervalSince1970: 1120),
              "a request made by hand with no cap: 120, expiring 120 s on")
        bad("a header with the cap field missing (six fields)", parts.dropLast().joined(separator: "\t") + "\n" + body)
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

// ============ 4b. what a person is shown before Allow ============
do {
    typealias D = Waiting.Ask.Display
    func clean(_ d: D) -> Bool { !(d.summary + d.full).unicodeScalars.contains { D.hidden($0) && $0 != "\n" } }
    let plain = D.make("ls -la /tmp")
    check(plain.summary == "ls -la /tmp" && plain.full == "ls -la /tmp" && plain.moreLines == 0 && !plain.escaped && !plain.isCut && !plain.needsFullView, "plain text: as it is, no full view needed")
    check(!D.make("ls\n").needsFullView && D.make("ls\n").moreLines == 0 && D.make("").summary == "", "a final line break isn't another line; empty is empty")
    // a second line behind a line break
    let two = D.make("ls\nrm -rf ~/x")
    check(two.summary == "ls ⏎ 1 more line" && two.moreLines == 1 && two.full == "ls\nrm -rf ~/x" && two.needsFullView && !two.escaped,
          "ls then rm -rf ~/x: the first line, the count, the whole text kept: \(two.summary)")
    check(!two.summary.contains("rm") && !two.summary.contains("\n"), "the summary never draws the second line, nor a line break")
    check(D.make("a\nb\nc\nd").summary == "a ⏎ 3 more lines" && D.make("a\r\nb\r\nc").moreLines == 2, "more lines counted (CRLF as one)")
    // a right-to-left override and the like
    let bidi = D.make("echo safe\u{202E}gpj.exe")
    check(bidi.escaped && bidi.needsFullView && bidi.summary.contains("⟦U+202E⟧") && clean(bidi) && bidi.summary == "echo safe⟦U+202E⟧gpj.exe", "a bidi override shown escaped: \(bidi.summary)")
    for (what, scalar, code) in [("a right-to-left isolate", "\u{2067}", "2067"), ("a left-to-right mark", "\u{200E}", "200E"), ("a zero-width space", "\u{200B}", "200B"),
                                 ("a zero-width joiner", "\u{200D}", "200D"), ("a word joiner", "\u{2060}", "2060"), ("a byte order mark", "\u{FEFF}", "FEFF"),
                                 ("a soft hyphen", "\u{00AD}", "00AD"), ("a no-break space", "\u{00A0}", "00A0"), ("an ideographic space", "\u{3000}", "3000"),
                                 ("an escape", "\u{1B}", "001B"), ("a bell", "\u{07}", "0007"), ("a tab", "\t", "0009"), ("a lone carriage return", "\r", "000D"),
                                 ("a line separator", "\u{2028}", "2028"), ("a tag character", "\u{E0041}", "E0041"), ("a variation selector", "\u{FE0F}", "FE0F"),
                                 ("a hangul filler", "\u{3164}", "3164"), ("a delete", "\u{7F}", "007F"), ("a C1 control", "\u{85}", "0085"), ("a private-use character", "\u{E000}", "E000")] {
        let d = D.make("a\(scalar)b")
        check(d.summary == "a⟦U+\(code)⟧b" && d.escaped && d.needsFullView && clean(d), "\(what): shown as ⟦U+\(code)⟧: \(d.summary)")
    }
    let fine = D.make("héllo wörld 日本語 🙂 \"quoted\" ~/x/y.txt")
    check(!fine.escaped && fine.summary == "héllo wörld 日本語 🙂 \"quoted\" ~/x/y.txt", "letters of other scripts, symbols and punctuation are shown as they are")
    // a cut summary says so, and the full text is whole
    let long = D.make(String(repeating: "a", count: 200))
    check(long.isCut && long.needsFullView && long.summary.hasSuffix("…") && long.summary.count == D.maxSummary + 1 && long.full.count == 200, "a long first line: cut with …, flagged, the full text whole")
    check(D.make(String(repeating: "a", count: D.maxSummary)).isCut == false, "exactly the limit isn't cut")
    // a request's own texts
    func req(_ input: String) -> Waiting.Ask.Request { Waiting.Ask.Request(id: "x", session: "s", tool: "Bash", toolInput: input, claudePid: 1, helperPid: 1, time: Date()) }
    let cmd = req(#"{"command":"ls\nrm -rf ~/x","description":"d"}"#)
    check(cmd.displayText.summary == "ls ⏎ 1 more line" && cmd.displayText.needsFullView && cmd.displayText.full == "ls\nrm -rf ~/x", "displayText: the command, the second line counted")
    check(cmd.inputText.full.contains("rm -rf ~/x") && cmd.inputText.full.contains("description") && cmd.inputText.full.contains("\n") && cmd.inputText.moreLines == 0, "inputText: every field, whole, on one summary line")
    // the whole request, not only the shown line: what else is in the input
    check(cmd.needsFullView, "a command with a second line needs the full view")
    check(!req(#"{"command":"ls -la","description":"list","timeout":5000}"#).needsFullView, "a plain command with its description and timeout: nothing more to see")
    check(!req(#"{"command":"ls -la"}"#).needsFullView && !req(#"{"foo":"bar"}"#).needsFullView, "a command alone; an input with no shown field is the shown text")
    check(req(##"{"file_path":"/a/b.txt","content":"#!/bin/sh\nrm -rf ~"}"##).needsFullView, "a Write: its content is beyond the shown path")
    check(req(#"{"file_path":"/a/b.txt","old_string":"a","new_string":"b"}"#).needsFullView, "an Edit: old_string and new_string are beyond the shown path")
    check(req(#"{"command":"ls","description":"d","dangerouslyDisableSandbox":true}"#).needsFullView, "a Bash with dangerouslyDisableSandbox: a field beyond the command")
    check(req(#"{"command":"ls","run_in_background":true}"#).needsFullView, "any other field beyond the shown one")
    check(req(#"{"command":"ls"#).needsFullView, "an input that isn't an object: nothing is judged, the full view is needed")
    check(req("{\"command\":\"echo \\u202Eevil\"}").needsFullView && req("{\"command\":\"\(String(repeating: "a", count: 200))\"}").needsFullView, "an escaped character, a cut: the full view")
    check(req(#"{"file_path":"/a/b.txt","content":"x"}"#).displayText.summary == "/a/b.txt" && req(#"{"foo":"bar"}"#).displayText.summary == #"{"foo":"bar"}"#, "displayText: the file, else the input")
    let spoof = req("{\"command\":\"echo \\u202Eevil\",\"note\":\"a\\u200Bb\"}")
    check(spoof.displayText.escaped && clean(spoof.displayText) && spoof.inputText.escaped && clean(spoof.inputText), "a bidi override and a zero-width space in a request's input: escaped in both views")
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

    // the heartbeat is renewed from the main queue, so an app whose main thread hangs goes stale: while nothing runs the main
    // queue (this script's main thread sleeps) it is not renewed; once the run loop turns, it is
    func spin(_ s: Double) { RunLoop.main.run(until: Date().addingTimeInterval(s)) }
    func heartbeatAge() -> Double {
        ((try? fm.attributesOfItem(atPath: dir + "/heartbeat"))?[.modificationDate] as? Date).map { now() - $0.timeIntervalSince1970 } ?? .infinity
    }
    setAge(dir + "/heartbeat", secondsAgo: 3600)
    pause(Waiting.Ask.Listener.beat + 1)
    check(heartbeatAge() > 3000, "a hung main queue: the heartbeat isn't renewed, it goes stale (\(Int(heartbeatAge())) s old)")
    spin(0.5)
    check(heartbeatAge() < 5, "the main queue turns again: the heartbeat is renewed (\(Int(heartbeatAge())) s old)")
    check(feed().count == 1, "the timer's looks went on meanwhile, quietly")

    // a request, end to end: the helper asks, the listener sees it, the app answers, the helper delivers
    let c = fakeClaude()
    let h = Proc(helper, [dir, home + "/cf-none", "20"], input: perm(), env: ["CLAUDE_PID": String(c.pid), "CLAUDE_CODE_ENTRYPOINT": "cli"])
    var req: Waiting.Ask.Request?
    do { let end = now() + 6; while now() < end, req == nil { req = feed().last?.requests.first; spin(0.05) } }
    check(req?.session == "sess-1" && req?.tool == "Bash" && req?.claudePid == c.pid && feed().last?.requests.count == 1, "the feed shows the request")
    check(!l.answer(id: "nope", .allow) && !l.answer(id: "../../etc/passwd", .allow) && !l.answer(id: "", .allow), "an unknown or unsafe id is refused")
    check(names(dir + "/ans").isEmpty, "…and writes nothing")
    if let id = req?.id {
        check(req?.digest == digestOf(Ask(dir: dir), id), "the request's digest is that of its file")
        check(l.answer(id: id, .allow), "answered")
        check(text(dir + "/ans/" + id) == "allow \(req?.digest ?? "?")\n" || !exists(dir + "/ans/" + id), "the answer is the word and the digest")
        check(!l.answer(id: id, .deny), "a second answer finds the name taken")
        let r = h.finish(5, tick: { spin(0.01) })
        check(r?.out == allowJSON, "the helper delivered the first answer: allow (\(r?.out ?? "running"))")
        var gotEnd: Waiting.Ask.Ended?
        do { let end = now() + 6; while now() < end, gotEnd == nil { gotEnd = feed().flatMap(\.ended).first; spin(0.05) } }
        check(gotEnd == Waiting.Ask.Ended(id: id, end: .answered), "the feed says it ended, answered: \(String(describing: gotEnd))")
        check(feed().last?.requests.isEmpty == true && names(dir + "/end").isEmpty && names(dir + "/req").isEmpty && names(dir + "/ans").isEmpty, "nothing left in the folder, no request listed")
        check(!l.answer(id: id, .allow), "an ended request takes no answer")
    }
    c.signal(SIGKILL)
    l.stop()
    check(!exists(dir + "/heartbeat"), "stop: the heartbeat is gone: nobody listens")
    let after = feed().count; spin(0.3)
    check(feed().count == after, "stop: the feed is quiet")
    check(!exists(dir + "/heartbeat"), "stop: a renewal that was queued does nothing after it (still no heartbeat)")
    // another process's heartbeat isn't taken away
    write(dir + "/heartbeat", "1\n"); l.stop()
    check(text(dir + "/heartbeat") == "1\n", "stop leaves a heartbeat that isn't this process's")
    // started and stopped at once, with the first renewal waiting on the main queue: nothing comes back after the stop
    try? fm.removeItem(atPath: dir + "/heartbeat")
    let quick = Waiting.Ask.Listener(folder: dir)
    check(quick.start(every: 0.01, onChange: { _ in }), "started again")
    quick.stop()
    spin(0.4)
    check(!exists(dir + "/heartbeat"), "stopped at once: no heartbeat after the queued renewals run")
    // a queue of its own for the renewal, where there is no main run loop
    let own = Waiting.Ask.Listener(folder: dir)
    check(own.start(every: 0.05, beatQueue: DispatchQueue(label: "check-beat"), onChange: { _ in }), "started with a queue of its own for the heartbeat")
    setAge(dir + "/heartbeat", secondsAgo: 3600)
    pause(Waiting.Ask.Listener.beat + 1)
    check(heartbeatAge() < 5, "renewed from that queue without the main one")
    own.stop()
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
    // the rule's edges, unchanged for a cap above 0: pending up to cap + 30 s, gone after; a long cap the same
    put("e2", helper: 4004, cap: 10); put("e3", helper: 4004, cap: 900); _ = l.poll()
    clock = clock.addingTimeInterval(39)
    u = l.poll()
    check(u.ended.isEmpty && Set(u.requests.map(\.id)) == ["e2", "e3"], "cap 10 at 39 s: still pending (the rule is cap + 30 s)")
    clock = clock.addingTimeInterval(2)
    u = l.poll()
    check(u.ended == [Waiting.Ask.Ended(id: "e2", end: .gone)] && u.requests.map(\.id) == ["e3"] && !exists(dir + "/req/e2"), "cap 10 at 41 s: gone; cap 900 stays")
    clock = clock.addingTimeInterval(900 + 30 - 41 - 1)
    u = l.poll()
    check(u.ended.isEmpty && u.requests.map(\.id) == ["e3"], "cap 900 just inside cap + 30 s: pending")
    clock = clock.addingTimeInterval(2)
    u = l.poll()
    check(u.ended == [Waiting.Ask.Ended(id: "e3", end: .gone)], "cap 900 past cap + 30 s: gone")
    // no deadline (cap 0): not gone by time while its helper lives, up to the helper's last-resort limit (the entry's
    // timeout, 3600 s) plus 30 s; then gone, so a phantom (a killed helper, its pid reused) can't stay answerable; gone at
    // once when the helper is
    put("n1", helper: 4004, cap: 0); _ = l.poll()
    check(l.poll().requests.map(\.id) == ["n1"] && l.poll().requests.first?.cap == 0, "a request with cap 0 is pending")
    clock = clock.addingTimeInterval(100)
    u = l.poll()
    check(u.ended.isEmpty && u.requests.map(\.id) == ["n1"] && exists(dir + "/req/n1"), "cap 0 100 s later: still pending")
    check(l.answer(id: "n1", .allow) && text(dir + "/ans/n1").hasPrefix("allow "), "a request with no deadline takes its answer long after the usual caps")
    try? fm.removeItem(atPath: dir + "/ans/n1")
    clock = clock.addingTimeInterval(3500)
    u = l.poll()
    check(u.ended.isEmpty && u.requests.map(\.id) == ["n1"] && exists(dir + "/req/n1"), "cap 0 one hour on: still pending")
    clock = clock.addingTimeInterval(29)
    u = l.poll()
    check(u.ended.isEmpty && u.requests.map(\.id) == ["n1"], "cap 0 at 3629 s: just inside 3600 + 30 s, pending")
    clock = clock.addingTimeInterval(2)
    u = l.poll()
    check(u.ended == [Waiting.Ask.Ended(id: "n1", end: .gone)] && u.requests.isEmpty && !exists(dir + "/req/n1"), "cap 0 past 3600 + 30 s with its pid still alive: gone, removed")
    put("n4", helper: 4004, cap: 0); _ = l.poll()
    living.remove(4004)
    u = l.poll()
    check(u.ended == [Waiting.Ask.Ended(id: "n4", end: .gone)] && u.requests.isEmpty && !exists(dir + "/req/n4"), "cap 0 with a dead helper pid: gone, removed, long before the limit")
    // cap 0 vanished with no word, and with an end word from its helper: as for any request
    living.insert(4004)
    put("n2", helper: 4004, cap: 0); _ = l.poll(); try? fm.removeItem(atPath: dir + "/req/n2")
    check(l.poll().ended == [Waiting.Ask.Ended(id: "n2", end: .gone)], "cap 0 vanished with no word: gone")
    put("n3", helper: 4004, cap: 0); _ = l.poll(); write(dir + "/end/n3", "elsewhere\n")
    check(l.poll().ended == [Waiting.Ask.Ended(id: "n3", end: .elsewhere)], "cap 0 with an end word: the word")
    // an old, missing or garbled cap in a request file is never "no deadline": it is not a request at all
    for (what, v) in [("empty", ""), ("a word", "x"), ("-1", "-1"), ("00", "00"), ("901", "901")] {
        let ms = Int64(clock.timeIntervalSince1970 * 1000)
        write(dir + "/req/g1", "a1\tg1\t\(ms)\t4004\t5001\tttys001\t\(v)\n" + payloadJSON(["hook_event_name": "PermissionRequest", "session_id": "s-g", "tool_name": "Edit"]))
        check(l.poll().requests.isEmpty, "the listener: a request file with a cap that is \(what) is not shown")
        try? fm.removeItem(atPath: dir + "/req/g1")
    }
    clock = Date()   // back to the real time: the files written next are young again
    _ = l.poll()
    living.insert(4001)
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
    let d1 = Waiting.Ask.Request.sha256(bytes(dir + "/req/a1") ?? Data())
    check(l.answer(id: "a1", .deny) && text(dir + "/ans/a1") == "deny \(d1)\n" && mode(dir + "/ans/a1") == 0o600 && !l.answer(id: "a1", .allow), "answer writes deny and the request's digest, owner only, once")
    check(names(dir + "/ans") == ["a1"], "no temp file left")
    // a request file rewritten after it was read: the digest no longer fits, no answer
    put("a3", helper: 4001); _ = l.poll()
    if let h = FileHandle(forWritingAtPath: dir + "/req/a3") { h.seekToEndOfFile(); h.write(Data(" ".utf8)); try? h.close() }
    check(!l.answer(id: "a3", .allow) && !exists(dir + "/ans/a3"), "a request rewritten since it was read takes no answer")
    living.remove(4001)
    put("a2", helper: 4001); _ = l.poll()
    check(!l.answer(id: "a2", .allow), "a request whose helper is gone takes no answer")
}

for p in Proc.all where p.running { kill(p.pid, SIGKILL) }   // only what this suite started, by pid
print("ask: \(passed) passed, \(failed) failed")
exit(failed == 0 ? 0 : 1)
