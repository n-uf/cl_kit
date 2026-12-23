// Waiting checks for ClaudeHooks' Waiting on you (Hooks/Waiting.swift, Hooks/WaitingHooks.swift) and the settings writer
// it adds its hooks with (Hooks/Settings.swift): compiled against ClaudeHooks and the layers below it only. Sample data
// only: a throwaway home, made-up session ids and folders, a sample managed-settings file; never a real Claude Code
// folder, its settings or its sessions. The helper runs with zsh as it would under Claude Code, with an empty
// environment but what each check gives it.
//
// Runs with HOME at Checks/.work/waiting/home (Checks/run.sh sets and guards it); it makes files only there.

import ClaudeAuth
@testable import ClaudeHooks
import Foundation

setbuf(stdout, nil)
let home = NSHomeDirectory()
guard home.hasSuffix("/Checks/.work/waiting/home") else { print("refusing: HOME is \(home)"); exit(2) }
var passed = 0, failed = 0
func check(_ ok: Bool, _ what: String, line: Int = #line) {
    if ok { passed += 1 } else { failed += 1; print("FAIL (line \(line)): \(what)") }
}
let fm = FileManager.default
func mkdir(_ p: String) { try? fm.createDirectory(atPath: p, withIntermediateDirectories: true) }
func write(_ p: String, _ s: String) { try? Data(s.utf8).write(to: URL(fileURLWithPath: p)) }
func bytes(_ p: String) -> Data? { fm.contents(atPath: p) }
func text(_ p: String) -> String { bytes(p).map { String(decoding: $0, as: UTF8.self) } ?? "" }
func json(_ p: String) -> [String: Any]? { bytes(p).flatMap { (try? JSONSerialization.jsonObject(with: $0)) as? [String: Any] } }
func same(_ a: Any?, _ b: Any?) -> Bool { guard let a, let b else { return a == nil && b == nil }; return (a as AnyObject).isEqual(b) }
func mode(_ p: String) -> Int { ((try? fm.attributesOfItem(atPath: p))?[.posixPermissions] as? NSNumber)?.intValue ?? -1 }
func refusal(_ f: () throws -> Any) -> ClaudeSettings.Refusal? {
    do { _ = try f(); return nil } catch let r as ClaudeSettings.Refusal { return r } catch { return nil }
}
let t0 = Date(timeIntervalSince1970: 1_796_000_000)
func at(_ s: Double) -> Date { t0.addingTimeInterval(s) }

/// A profile's folder in the throwaway home, emptied.
func profile(_ name: String) -> AuthFolder {
    let p = home + "/" + name
    try? fm.removeItem(atPath: p)
    mkdir(p)
    return AuthFolder(path: p, isDefault: false, home: home)
}
/// The Claude Code the hooks were made for, as `claude --version` answers.
let version = "2.1.326 (Claude Code)"
@discardableResult
func installing(helper: String, log: String, folder: AuthFolder, backup: URL?) throws -> ClaudeSettings.Change {
    try Waiting.install(helper: helper, log: log, folder: folder, backup: backup, claudeVersion: version)
}
func planning(helper: String, log: String, folder: AuthFolder) throws -> ClaudeSettings.Change {
    try Waiting.planInstall(helper: helper, log: log, folder: folder, claudeVersion: version)
}
let helper = home + "/App Support/cl kit's helper/waiting-hook"
let log = home + "/App Support/logs/main.log"
mkdir((helper as NSString).deletingLastPathComponent)
mkdir((log as NSString).deletingLastPathComponent)

/// What a person might have: two-space JSON as Claude Code writes it, with hooks of their own.
let userFile = """
{
  "model": "opus",
  "permissions": {
    "allow": [
      "Bash(git status)"
    ]
  },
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
    "Stop": [
      {
        "hooks": [
          {
            "type": "command",
            "command": "say done"
          }
        ]
      }
    ]
  },
  "env": {"A": "1", "ÜNÏ\\u00e9": "tab\\there"}
}

"""

func ourEntries(_ o: [String: Any]?) -> [String] {
    guard let all = o?["hooks"] as? [String: Any] else { return [] }
    var out: [String] = []
    for (event, groups) in all {
        for g in (groups as? [Any]) ?? [] {
            for h in ((g as? [String: Any])?["hooks"] as? [Any]) ?? [] {
                if Waiting.isOurs(helper)(h) { out.append(event) }
            }
        }
    }
    return out.sorted()
}

// ============ 1. the settings writer: install, then remove, byte-identical ============
do {
    // the person's file as it comes, in several layouts
    let layouts: [(String, String)] = [
        ("two spaces, Claude Code's", userFile),
        ("one line", #"{"model":"opus","hooks":{"Stop":[{"hooks":[{"type":"command","command":"say hi"}]}]}}"#),
        ("four spaces, CRLF", "{\r\n    \"model\": \"opus\",\r\n    \"hooks\": {\r\n        \"Stop\": [\r\n            {\"hooks\": [{\"type\": \"command\", \"command\": \"say hi\"}]}\r\n        ]\r\n    }\r\n}\r\n"),
        ("tabs, no hooks", "{\n\t\"model\": \"opus\"\n}\n"),
        ("empty object", "{}"),
        ("empty object, newline", "{}\n"),
        ("a byte order mark", "\u{FEFF}{\n  \"model\": \"opus\"\n}\n"),
        ("hooks empty lists kept by the person", "{\n  \"hooks\": {\n    \"Stop\": [\n      {\"hooks\": [{\"type\": \"command\", \"command\": \"say hi\"}]}\n    ]\n  }\n}\n"),
    ]
    for (name, original) in layouts {
        let f = profile(".claude-layout")
        let path = ClaudeSettings(folder: f).path
        write(path, original)
        let before = json(path)
        do {
            let plan = try planning(helper: helper, log: log, folder: f)
            check(text(path) == original, "\(name): planning writes nothing")
            check(!plan.isEmpty && plan.added.joined().contains("waiting-hook"), "\(name): the plan adds the helper's entries: \(plan.added.count)")
            try ClaudeSettings(folder: f).apply(plan, backup: nil)
            let after = json(path)
            check(after != nil, "\(name): the file stays JSON")
            check(ourEntries(after) == Waiting.hooks.map(\.event).sorted(), "\(name): one entry per hook: \(ourEntries(after))")
            check(Waiting.installed(helper: helper, log: log, folder: f), "\(name): installed")
            // the person's own keys and hooks as they were, theirs first
            let mine = after ?? [:]
            for k in ["model", "permissions", "env"] { check(same(mine[k], before?[k]), "\(name): \(k) untouched") }
            let theirs = (before?["hooks"] as? [String: Any]) ?? [:], now = (mine["hooks"] as? [String: Any]) ?? [:]
            for (event, groups) in theirs {
                let was = (groups as? [Any]) ?? [], has = (now[event] as? [Any]) ?? []
                check(same(Array(has.prefix(was.count)), was), "\(name): the person's \(event) hooks first, unchanged")
            }
            // installed again: nothing to do
            check(try planning(helper: helper, log: log, folder: f).isEmpty, "\(name): installing again changes nothing")
            // removed: the very bytes
            let removal = try Waiting.remove(helper: helper, folder: f, backup: nil)
            check(!removal.isEmpty, "\(name): the removal takes something out")
            check(text(path) == original, "\(name): byte-identical after removal: \(text(path).debugDescription)")
            check(!Waiting.installed(helper: helper, log: log, folder: f), "\(name): not installed after removal")
            check(try Waiting.planRemove(helper: helper, folder: f).isEmpty, "\(name): removing again changes nothing")
        } catch {
            check(false, "\(name): refused: \(error)")
        }
    }

    // no file yet: made owner-only, holding only ours; removed: an empty object left, no backup made of nothing
    let f = profile(".claude-new")
    let path = ClaudeSettings(folder: f).path
    let backup = URL(fileURLWithPath: home + "/App Support/backup-new.json")
    try? fm.removeItem(at: backup)
    do {
        let c = try installing(helper: helper, log: log, folder: f, backup: backup)
        check(c.before == nil && fm.fileExists(atPath: path), "no file: one made")
        check(mode(path) == 0o600, "a new settings file is owner-only: \(String(mode(path), radix: 8))")
        var isDir: ObjCBool = false
        check(fm.fileExists(atPath: Waiting.pending(log), isDirectory: &isDir) && isDir.boolValue && mode(Waiting.pending(log)) == 0o700,
              "install makes the log's pending folder, owner-only")
    } catch { check(false, "no file: refused \(error)") }

    // the pending folder made again when something else is in its place: a file, a link (its target untouched), a wide folder
    let pl = home + "/App Support/logs/pending-check.log", pp = Waiting.pending(home + "/App Support/logs/pending-check.log")
    let target = home + "/pending-target"
    for (what, make) in [("a file", { write(pp, "x") }), ("a link", { mkdir(target); try? fm.createSymbolicLink(atPath: pp, withDestinationPath: target) }),
                         ("a folder open to all", { mkdir(pp); chmod(pp, 0o777) })] as [(String, () -> Void)] {
        try? fm.removeItem(atPath: pp)
        make()
        var d: ObjCBool = false
        check(Waiting.preparePending(pl) && fm.fileExists(atPath: pp, isDirectory: &d) && d.boolValue && mode(pp) == 0o700
              && (try? fm.destinationOfSymbolicLink(atPath: pp)) == nil, "\(what) where the pending folder goes: an owner-only folder now")
    }
    check(fm.fileExists(atPath: target), "the link's target untouched")
    do {
        check(!fm.fileExists(atPath: backup.path), "no file before: no backup")
        check(json(path).map { Set($0.keys) == ["hooks"] } ?? false, "it holds the hooks only")
        try Waiting.remove(helper: helper, folder: f, backup: nil)
        check(text(path) == "{}\n", "removed: an empty object: \(text(path).debugDescription)")
    } catch { check(false, "no file: refused \(error)") }

    // nothing to remove from a file that isn't there: nothing made
    let g = profile(".claude-none")
    check((try? Waiting.planRemove(helper: helper, folder: g).isEmpty) == true, "no file, nothing to remove: an empty change")
    check(!fm.fileExists(atPath: ClaudeSettings(folder: g).path), "and no file made")
}

// ============ 2. the person's hooks: never replaced or reordered; exactly ours out ============
do {
    let f = profile(".claude-mixed")
    let s = ClaudeSettings(folder: f)
    write(s.path, userFile)
    let backup = URL(fileURLWithPath: home + "/App Support/backup-mixed.json")
    do {
        try installing(helper: helper, log: log, folder: f, backup: backup)
        check(bytes(backup.path) == Data(userFile.utf8), "the backup is the file as it was, byte for byte")
        check(mode(backup.path) == 0o600, "the backup is owner-only")

        // the person adds a Stop group after ours, and an entry of theirs to our Notification group
        let theirs = ClaudeSettings.Value.object([.init("hooks", .array([.object([.init("type", .string("command")), .init("command", .string("afplay ding.aiff"))])]))])
        try s.apply(try s.plan([.append(["hooks", "Stop"], theirs),
                                .append(["hooks", "Notification", 0, "hooks"], .object([.init("type", .string("command")), .init("command", .string("echo mine"))]))]),
                    backup: nil)
        let with = json(s.path)
        try Waiting.remove(helper: helper, folder: f, backup: nil)
        let after = json(s.path)
        check(ourEntries(after).isEmpty, "every entry of the helper out: \(ourEntries(after))")
        let stop = ((after?["hooks"] as? [String: Any])?["Stop"] as? [Any]) ?? []
        check(stop.count == 2 && same(stop[1], theirs.foundation), "the person's later Stop group kept, after their first")
        let note = ((after?["hooks"] as? [String: Any])?["Notification"] as? [Any]) ?? []
        check(note.count == 1 && (((note[0] as? [String: Any])?["hooks"] as? [Any])?.count == 1), "their entry in our group kept, the group with it")
        check(same((after?["hooks"] as? [String: Any])?["PreToolUse"], (with?["hooks"] as? [String: Any])?["PreToolUse"]), "PreToolUse untouched")
        for k in ["UserPromptSubmit", "PostToolBatch", "StopFailure", "SessionEnd"] {
            check((after?["hooks"] as? [String: Any])?[k] == nil, "\(k): the list ours alone made is gone")
        }
    } catch { check(false, "mixed: refused \(error)") }

    // a moved app: the old helper's entries taken out, the new one's in, one set
    let g = profile(".claude-moved")
    let old = home + "/Old Place/waiting-hook"
    do {
        try installing(helper: old, log: log, folder: g, backup: nil)
        try installing(helper: helper, log: log, folder: g, backup: nil)
        check(ourEntries(json(ClaudeSettings(folder: g).path)).count == 6, "two helpers: each has its own entries")
        try Waiting.remove(helper: old, folder: g, backup: nil)
        let o = json(ClaudeSettings(folder: g).path)
        check(ourEntries(o) == Waiting.hooks.map(\.event).sorted(), "the old helper's out, the new one's in")
        // the log moved: one set, the new log
        let log2 = home + "/App Support/logs/main-2.log"
        try installing(helper: helper, log: log2, folder: g, backup: nil)
        let o2 = json(ClaudeSettings(folder: g).path)
        check(ourEntries(o2).count == 6 && Waiting.installed(helper: helper, log: log2, folder: g)
              && !Waiting.installed(helper: helper, log: log, folder: g), "installed with another log: one set, the new log")
    } catch { check(false, "moved: refused \(error)") }

    // the exact JSON for Details is what goes in
    let d = Waiting.details(helper: helper, log: log)
    let dj = (try? JSONSerialization.jsonObject(with: Data(d.utf8))) as? [String: Any]
    let h = profile(".claude-details")
    _ = try? installing(helper: helper, log: log, folder: h, backup: nil)
    check(dj != nil && same(dj, json(ClaudeSettings(folder: h).path)), "Details is the exact JSON added")
    for hk in Waiting.hooks {
        let g = (((dj?["hooks"] as? [String: Any])?[hk.event] as? [Any])?.first as? [String: Any])?["hooks"] as? [[String: Any]]
        let e = g?.first ?? [:]
        check(e["type"] as? String == "command" && (e["async"] as? Bool ?? false) == hk.async && (e["timeout"] as? Int) == hk.timeout,
              "\(hk.event): async \(hk.async), timeout \(String(describing: hk.timeout))")
    }
    check(Waiting.hooks.map(\.event) == ["Notification", "UserPromptSubmit", "PostToolBatch", "Stop", "StopFailure", "SessionEnd"],
          "the six hooks")
    let noteGroup = ((dj?["hooks"] as? [String: Any])?["Notification"] as? [Any])?.first as? [String: Any]
    check(noteGroup?["matcher"] as? String == "permission_prompt|worker_permission_prompt|elicitation_dialog|elicitation_url_dialog|agent_needs_input"
          && Waiting.hooks.filter { $0.matcher != nil }.map(\.event) == ["Notification"], "Notification only for its five ask kinds; the others for all")
    check(Waiting.hooks.filter(\.async).map(\.event) == ["Notification", "UserPromptSubmit", "PostToolBatch"]
          && Waiting.hooks.filter { !$0.async }.allSatisfy { $0.timeout == 1 }, "async for the asks and clears; Stop, StopFailure, SessionEnd wait a second at most")
    check(Waiting.command(helper: "/A B/it's", log: "/L/l.log", event: "Stop") == #"[ -x '/A B/it'\''s' ] && '/A B/it'\''s' '/L/l.log' Stop; exit 0"#,
          "the command: quoted, run only while there, a success always")
}

// ============ 3. the settings writer: refusals, and the file untouched ============
do {
    let f = profile(".claude-hostile")
    let s = ClaudeSettings(folder: f)
    func install() throws -> Any { try installing(helper: helper, log: log, folder: f, backup: nil) }

    // a link: refused, its target untouched
    let target = home + "/dotfiles-settings.json"
    write(target, userFile)
    try? fm.createSymbolicLink(atPath: s.path, withDestinationPath: target)
    check(refusal(install) == .link, "a link: refused")
    check(text(target) == userFile, "the link's target untouched")
    try? fm.removeItem(atPath: s.path)

    // a folder, a FIFO: not a plain file (never opened, never blocking)
    mkdir(s.path)
    check(refusal(install) == .notRegular, "a folder named settings.json: refused")
    try? fm.removeItem(atPath: s.path)
    mkfifo(s.path, 0o600)
    check(refusal(install) == .notRegular, "a FIFO: refused without blocking")
    try? fm.removeItem(atPath: s.path)

    // not JSON, not an object, trailing junk, too deep, too large: refused, untouched
    for (name, content, want) in [("not JSON", "{\"model\": opus}", ClaudeSettings.Refusal.notJSON),
                                  ("a comment", "{\n  // mine\n  \"model\": \"opus\"\n}", .notJSON),
                                  ("trailing junk", "{} x", .notJSON),
                                  ("an array", "[1, 2]", .notObject),
                                  ("a string", "\"hooks\"", .notObject),
                                  ("too deep", String(repeating: "[", count: 300) + String(repeating: "]", count: 300), .notJSON),
                                  ("hooks a string", "{\"hooks\": \"none\"}", .wrongShape(["hooks", "Notification"])),
                                  ("Stop an object", "{\"hooks\": {\"Stop\": {}}}", .wrongShape(["hooks", "Stop"]))] {
        write(s.path, content)
        let r = refusal(install)
        check(r == want || (name == "too deep" && (r == .notObject || r == .notJSON)), "\(name): refused (\(String(describing: r)))")
        check(text(s.path) == content, "\(name): untouched")
        check(!(r?.reason.isEmpty ?? true) && !(r?.reason.lowercased().contains("cl_") ?? true), "\(name): a plain reason, no app named")
    }
    write(s.path, "{\"a\": \"" + String(repeating: "x", count: ClaudeSettings.max) + "\"}")
    check(refusal(install) == .tooLarge, "over 1 MB: refused")

    // read-only: the file, its folder, an immutable flag
    write(s.path, userFile)
    chmod(s.path, 0o444)
    check(refusal(install) == .readOnly, "a read-only file: refused")
    chmod(s.path, 0o644)
    chmod(f.path, 0o555)
    check(refusal(install) == .readOnly, "a read-only folder: refused")
    chmod(f.path, 0o755)
    chflags(s.path, UInt32(UF_IMMUTABLE))
    check(refusal(install) == .readOnly, "a locked file: refused")
    chflags(s.path, 0)
    check(text(s.path) == userFile, "all of those: untouched")

    // no folder: refused, never made
    let gone = AuthFolder(path: home + "/.claude-gone", isDefault: false, home: home)
    check(refusal({ try installing(helper: helper, log: log, folder: gone, backup: nil) }) == .noFolder, "no folder: refused")
    check(!fm.fileExists(atPath: gone.path), "the folder never made")

    // changed between the plan and the write: nothing written
    write(s.path, userFile)
    do {
        let plan = try planning(helper: helper, log: log, folder: f)
        write(s.path, userFile + " ")
        check(refusal({ try s.apply(plan, backup: nil) }) == .changedMeanwhile, "changed meanwhile: refused")
        check(text(s.path) == userFile + " ", "the newer file kept")
    } catch { check(false, "changed meanwhile: \(error)") }

    // a backup that can't be written: nothing written
    write(s.path, userFile)
    do {
        let plan = try planning(helper: helper, log: log, folder: f)
        check(refusal({ try s.apply(plan, backup: URL(fileURLWithPath: home + "/no such folder/b.json")) }) == .backupFailed, "no backup: refused")
        check(text(s.path) == userFile, "and nothing written")
    } catch { check(false, "backup: \(error)") }

    // the mode kept; no temp file left
    write(s.path, userFile)
    chmod(s.path, 0o640)
    _ = try? installing(helper: helper, log: log, folder: f, backup: nil)
    check(mode(s.path) == 0o640, "the file's mode kept: \(String(mode(s.path), radix: 8))")
    let left = ((try? fm.contentsOfDirectory(atPath: f.path)) ?? []).filter { $0.hasSuffix(".tmp") }
    check(left.isEmpty, "no temp file left: \(left)")

    // a temp file left by a run that ended half-way: swept once an hour old; a young one, or someone else's name, kept
    let stale = f.path + "/.settings.json.99999.dead0000.tmp", young = f.path + "/.settings.json.99998.live0000.tmp"
    let other = f.path + "/.other.json.1.x.tmp"
    for p in [stale, young, other] { write(p, "half") }
    try? fm.setAttributes([.modificationDate: Date().addingTimeInterval(-7200)], ofItemAtPath: stale)
    try? fm.setAttributes([.modificationDate: Date().addingTimeInterval(-7200)], ofItemAtPath: other)
    write(s.path, userFile)
    _ = try? installing(helper: helper, log: log, folder: f, backup: nil)
    check(!fm.fileExists(atPath: stale) && fm.fileExists(atPath: young) && fm.fileExists(atPath: other), "a stale temp swept; a young one and another file's kept")

    // the file's extended attributes kept through the rename
    write(s.path, userFile)
    setxattr(s.path, "com.example.note", "kept", 4, 0, 0)
    _ = try? installing(helper: helper, log: log, folder: f, backup: nil)
    var note = [UInt8](repeating: 0, count: 8)
    check(getxattr(s.path, "com.example.note", &note, 8, 0, 0) == 4 && Array(note.prefix(4)) == Array("kept".utf8), "extended attributes kept")

    // a hard link: refused, both names untouched
    write(s.path, userFile)
    let twin = home + "/settings-twin.json"
    try? fm.removeItem(atPath: twin)
    link(s.path, twin)
    check(refusal(install) == .hardLink, "a hard-linked settings.json: refused")
    check(text(s.path) == userFile && text(twin) == userFile, "both names untouched")
    try? fm.removeItem(atPath: twin)

    // Claude Code too old, or its version not known: refused before the file is even read
    write(s.path, userFile)
    for (v, ok) in [("2.1.326 (Claude Code)", true), ("2.1.400", true), ("2.2.0", true), ("3.0", true), ("2.1.325 (Claude Code)", false),
                    ("1.9.999", false), ("2.1", false), ("Claude Code", false)] {
        check(Waiting.versionOK(v) == ok, "version \(v): \(ok ? "new enough" : "too old or not known")")
    }
    check(!Waiting.versionOK(nil), "no version: not known")
    do {
        _ = try Waiting.planInstall(helper: helper, log: log, folder: f, claudeVersion: "2.1.300 (Claude Code)")
        check(false, "too old: should be refused")
    } catch let r as Waiting.Refusal {
        check(r == .claudeTooOld(found: "2.1.300 (Claude Code)", minimum: Waiting.minimumClaude) && r.reason.contains("2.1.326"), "too old: refused, a plain reason: \(r.reason)")
    } catch { check(false, "too old: \(error)") }
    check(text(s.path) == userFile, "too old: untouched")
}

// ============ 3b. the safety net: a plan whose text means something else is refused ============
do {
    let f = profile(".claude-net")
    let s = ClaudeSettings(folder: f)
    write(s.path, "{\n  \"allow\": [\n    \"a\",\n    \"b\"\n  ]\n}\n")
    // a match that answers differently each time it is asked: the splice and the parsed edit disagree
    var n = 0
    let fickle: (Any) -> Bool = { _ in n += 1; return n % 2 == 1 }
    check(refusal({ try s.plan([.remove(["allow"], where: fickle, prune: false)]) }) == .unsafeEdit, "text and meaning apart: unsafeEdit")
    // strictly: true isn't 1
    check(!ClaudeSettings.same(NSNumber(value: true), NSNumber(value: 1)) && ClaudeSettings.same(NSNumber(value: 1), NSNumber(value: 1.0))
          && !ClaudeSettings.same(["a": 1], ["a": true]) && ClaudeSettings.same(["a": [1, "x", NSNull()]], ["a": [1, "x", NSNull()]]),
          "the comparison is strict: a boolean is never a number")
    // an entry of ours with "async": 1 isn't ours as installed
    let h = profile(".claude-async1")
    _ = try? installing(helper: helper, log: log, folder: h, backup: nil)
    let p = ClaudeSettings(folder: h).path
    let swapped = text(p).replacingOccurrences(of: "\"async\": true", with: "\"async\": 1")
    write(p, swapped)
    check(!Waiting.installed(helper: helper, log: log, folder: h), "\"async\": 1 isn't installed as it should be")
    // duplicate keys: refused, or edited so the result is still right; never broken
    write(s.path, "{\"hooks\": {\"Stop\": []}, \"hooks\": {}}")
    let before = text(s.path)
    if let r = refusal({ try installing(helper: helper, log: log, folder: f, backup: nil) }) {
        check(r == .unsafeEdit && text(s.path) == before, "duplicate keys: refused (\(r)), untouched")
    } else {
        check(json(s.path) != nil && Waiting.installed(helper: helper, log: log, folder: f), "duplicate keys: still JSON, installed")
    }
}

// ============ 4. the writer for a permissions editor: permissions.allow ============
do {
    let f = profile(".claude-perms")
    let s = ClaudeSettings(folder: f)
    write(s.path, userFile)
    do {
        let add = try s.plan([.append(["permissions", "allow"], .string("Bash(npm test:*)"))])
        check(add.added == [",\n      \"Bash(npm test:*)\""], "appended in the list's own layout: \(add.added)")
        try s.apply(add, backup: nil)
        let allow = (json(s.path)?["permissions"] as? [String: Any])?["allow"] as? [String]
        check(allow == ["Bash(git status)", "Bash(npm test:*)"], "permissions.allow: theirs, then the new one")
        try s.apply(try s.plan([.remove(["permissions", "allow"], where: { ($0 as? String) == "Bash(npm test:*)" }, prune: false)]), backup: nil)
        check(text(s.path) == userFile, "removed: byte-identical")
        // made where there was none, pruned when emptied
        write(s.path, "{\n  \"model\": \"opus\"\n}\n")
        try s.apply(try s.plan([.append(["permissions", "allow"], .string("WebFetch(domain:example.com)"))]), backup: nil)
        check(((json(s.path)?["permissions"] as? [String: Any])?["allow"] as? [String]) == ["WebFetch(domain:example.com)"], "made: permissions.allow")
        try s.apply(try s.plan([.remove(["permissions", "allow"], where: { _ in true }, prune: true)]), backup: nil)
        check(text(s.path) == "{\n  \"model\": \"opus\"\n}\n", "pruned: byte-identical")
        // the value read
        check((try s.value())?["model"] as? String == "opus", "value(): the object")
        // a string with every kind of character, written and read back
        let odd = "q\"uote\\ tab\t nl\n é 🙂 \u{1}"
        try s.apply(try s.plan([.append(["permissions", "allow"], .string(odd))]), backup: nil)
        check(((json(s.path)?["permissions"] as? [String: Any])?["allow"] as? [String]) == [odd], "every kind of character escaped and read back")
    } catch { check(false, "permissions: \(error)") }
}

// ============ 5. hooks switched off ============
do {
    let f = profile(".claude-off")
    let file = home + "/managed-settings.json", dropIns = home + "/managed-settings.d"
    let machine = home + "/Managed Preferences/com.anthropic.claudecode.plist", user = home + "/Managed Preferences/ann/com.anthropic.claudecode.plist"
    for p in [file, dropIns, home + "/Managed Preferences"] { try? fm.removeItem(atPath: p) }
    mkdir(dropIns); mkdir(home + "/Managed Preferences/ann")
    let managed = Waiting.Managed(file: file, dropIns: dropIns, plists: [machine, user])
    let s = ClaudeSettings(folder: f)
    func plist(_ p: String, _ o: [String: Any]) {
        try? PropertyListSerialization.data(fromPropertyList: o, format: .binary, options: 0).write(to: URL(fileURLWithPath: p))
    }
    // an administrator's drop-in, and a device manager's profile, by key names only
    write(dropIns + "/10-team.json", "{\"model\": \"opus\"}")
    write(dropIns + "/20-hooks.json", "{\"allowManagedHooksOnly\": true}")
    write(dropIns + "/30-notes.txt", "{\"disableAllHooks\": true}")
    check(Waiting.hooksOff(folder: f, managed: managed) == .managedOnly(path: dropIns + "/20-hooks.json"), "a drop-in (*.json only): managed hooks only")
    try? fm.removeItem(atPath: dropIns + "/20-hooks.json")
    plist(user, ["disableAllHooks": true])
    check(Waiting.hooksOff(folder: f, managed: managed) == .disabled(path: user), "a device manager's profile for the user: hooks off")
    plist(user, ["disableAllHooks": 1])
    check(Waiting.hooksOff(folder: f, managed: managed) == nil, "a number isn't true")
    plist(machine, ["allowManagedHooksOnly": true])
    check(Waiting.hooksOff(folder: f, managed: managed) == .managedOnly(path: machine), "a device manager's profile for the Mac: managed hooks only")
    for p in [machine, user] { try? fm.removeItem(atPath: p) }
    check(Waiting.Managed.mac.dropIns == "/Library/Application Support/ClaudeCode/managed-settings.d"
          && Waiting.Managed.mac.plists.first == "/Library/Managed Preferences/com.anthropic.claudecode.plist", "the Mac's places")
    let managedFile = file
    let managedLegacy = managed
    check(Waiting.hooksOff(folder: f, managed: managedLegacy) == nil, "nothing says so: hooks may run")
    write(s.path, "{\"disableAllHooks\": true}")
    check(Waiting.hooksOff(folder: f, managed: managedLegacy) == .disabled(path: s.path), "the profile's disableAllHooks")
    write(s.path, "{\"disableAllHooks\": \"true\", \"allowManagedHooksOnly\": true}")
    check(Waiting.hooksOff(folder: f, managed: managedLegacy) == nil, "a string isn't true; allowManagedHooksOnly in the profile's own settings counts for nothing")
    write(f.path + "/remote-settings.json", "{\"allowManagedHooksOnly\": true}")
    check(Waiting.hooksOff(folder: f, managed: managedLegacy) == .managedOnly(path: f.path + "/remote-settings.json"), "remote settings: managed hooks only")
    try? fm.removeItem(atPath: f.path + "/remote-settings.json")
    write(managedFile, "{\"disableAllHooks\": true}")
    check(Waiting.hooksOff(folder: f, managed: managedLegacy) == .disabled(path: managedFile), "managed settings: all hooks off")
    write(managedFile, "not json")
    check(Waiting.hooksOff(folder: f, managed: managedLegacy) == nil, "a managed file that isn't JSON: says nothing")
    check(Waiting.managedSettings == "/Library/Application Support/ClaudeCode/managed-settings.json", "the managed settings' place")
}

// ============ 6. the helper: one line per event, nothing else ============
func run(_ exe: String, _ args: [String], input: String, env: [String: String] = [:]) -> (status: Int32, out: String) {
    let p = Process()
    p.executableURL = URL(fileURLWithPath: exe)
    p.arguments = args
    p.environment = ["PATH": "/usr/bin:/bin"].merging(env) { $1 }
    p.currentDirectoryURL = URL(fileURLWithPath: home)
    let i = Pipe(), o = Pipe()
    p.standardInput = i; p.standardOutput = o; p.standardError = o
    do { try p.run() } catch { return (-1, "\(error)") }
    try? i.fileHandleForWriting.write(contentsOf: Data(input.utf8))
    try? i.fileHandleForWriting.close()
    let out = o.fileHandleForReading.readDataToEndOfFile()
    p.waitUntilExit()
    return (p.terminationStatus, String(decoding: out, as: UTF8.self))
}
func payload(_ o: [String: Any]) -> String { String(decoding: try! JSONSerialization.data(withJSONObject: o), as: UTF8.self) }
func events(_ p: String) -> [Waiting.Event] { text(p).split(separator: "\n").compactMap { Waiting.Event.parse($0) } }
do {
    check(Waiting.writeHelper(to: URL(fileURLWithPath: helper)), "the helper written")
    check(mode(helper) == 0o700, "the helper: owner-only, runnable: \(String(mode(helper), radix: 8))")
    let secret = "SECRET-message-words"
    let hl = home + "/App Support/logs/helper.log"
    try? fm.removeItem(atPath: hl)
    let base: [String: Any] = ["session_id": "sess-1", "cwd": "/Users/sample/my-app", "transcript_path": "/Users/sample/\(secret).jsonl",
                               "message": secret, "prompt": secret, "tool_input": ["command": secret], "last_assistant_message": secret]
    var outs: [String] = []
    func hook(_ event: String, _ extra: [String: Any] = [:], env: [String: String] = [:]) {
        let r = run(helper, [hl, event], input: payload(base.merging(extra) { $1 }), env: env)
        check(r.status == 0, "\(event): exit 0")
        outs.append(r.out)
    }
    for t in ["permission_prompt", "worker_permission_prompt", "elicitation_dialog", "elicitation_url_dialog", "agent_needs_input", "idle_prompt", "auth_success"] {
        hook("Notification", ["notification_type": t], env: ["CLAUDE_PID": "4242", "CLAUDE_CODE_SESSION_ATTENDED": "1"])
    }
    hook("Stop", ["background_tasks": [["id": "b1"]]])
    hook("Stop", ["session_crons": [["id": "loop-1", "cron": "*/5 * * * *"]]])
    hook("Stop", ["background_tasks": [], "session_crons": []])
    hook("Stop")
    hook("StopFailure", ["error": secret])
    hook("UserPromptSubmit")
    hook("PostToolBatch")   // nothing pending any more: nothing
    hook("SessionEnd", ["reason": "clear"])
    hook("PreToolUse")   // not one of ours: nothing
    let e = events(hl)
    let whats = e.map { ev -> String in if case .wait(let r) = ev.kind { return r.rawValue }; return "clear" }
    check(whats == ["needsPermission", "needsPermission", "question", "question", "question", "paused", "paused", "finished", "finished", "failed", "clear"],
          "each event's reason (crons: paused); idle_prompt, auth_success, other events and clears with nothing pending write nothing: \(whats)")
    check(!fm.fileExists(atPath: Waiting.pending(hl) + "/sess-1"), "the clear took the session's pending mark")
    check(mode(Waiting.pending(hl)) == 0o700, "the pending folder is owner-only")
    check(text(hl).split(separator: "\n").count == e.count, "every line is one the reader takes")
    check(e.allSatisfy { $0.session == "sess-1" }, "the session from the payload")
    check(e.first?.pid == 4242 && e.first?.attended == true && e.last?.pid == nil && e.last?.attended == nil, "pid and attended from the environment, when given")
    check(e.filter { if case .wait = $0.kind { return true }; return false }.allSatisfy { $0.cwd == "/Users/sample/my-app" }, "the folder on every wait")
    check(!text(hl).contains(secret) && !text(hl).contains("transcript"), "never a message, prompt, tool input, answer or transcript path")
    check(outs.allSatisfy(\.isEmpty), "the helper prints nothing (a UserPromptSubmit hook's output would reach the model)")
    let now = Date()
    check(e.allSatisfy { abs($0.time.timeIntervalSince(now)) < 120 }, "the helper's own time, in milliseconds")
    check(text(hl).split(separator: "\n").allSatisfy { $0.utf8.count < Waiting.Event.maxLine }, "every line under 512 bytes")

    // the environment's session first; a hostile one cleaned; none at all: nothing
    try? fm.removeItem(atPath: hl)
    _ = run(helper, [hl, "Stop"], input: payload(["session_id": "payload-sess"]), env: ["CLAUDE_CODE_SESSION_ID": "env-sess"])
    _ = run(helper, [hl, "Stop"], input: payload(["session_id": "../x; rm -rf ~"]))
    _ = run(helper, [hl, "Stop"], input: "not json")
    _ = run(helper, [hl, "Stop"], input: "")
    check(events(hl).map(\.session) == ["env-sess", "xrm-rf"], "the environment's session; a hostile one cleaned; none: no line: \(events(hl).map(\.session))")
    check(((try? fm.contentsOfDirectory(atPath: Waiting.pending(hl))) ?? []).sorted() == ["env-sess", "xrm-rf"], "a mark per session waiting, by its cleaned id")

    // a subagent's tool batch never clears the session's ask; the session's own does
    try? fm.removeItem(atPath: hl)
    try? fm.removeItem(atPath: Waiting.pending(hl))
    _ = run(helper, [hl, "Notification"], input: payload(["session_id": "main", "cwd": "/w", "notification_type": "permission_prompt"]))
    let sub = #"{"session_id":"main","transcript_path":"/t","cwd":"/w","permission_mode":"default","agent_id":"agent-7","agent_type":"general","hook_event_name":"PostToolBatch","tool_calls":[]}"#
    _ = run(helper, [hl, "PostToolBatch"], input: sub)
    _ = run(helper, [hl, "PostToolBatch"], input: sub, env: ["CLAUDE_CODE_SESSION_ID": "main"])
    check(events(hl).count == 1 && fm.fileExists(atPath: Waiting.pending(hl) + "/main"), "a subagent's batch (agent_id): nothing written, the ask still pending")
    let mainBatch = #"{"session_id":"main","cwd":"/w","hook_event_name":"PostToolBatch","tool_calls":[{"input":{"command":"echo \",\"agent_id\":\"x\""}}]}"#
    _ = run(helper, [hl, "PostToolBatch"], input: mainBatch)
    check(events(hl).map(\.kind) == [.wait(.needsPermission), .clear], "the session's own batch (an agent_id only inside a string): cleared")
    check(!fm.fileExists(atPath: Waiting.pending(hl) + "/main"), "and its mark gone")
    _ = run(helper, [hl, "PostToolBatch"], input: mainBatch)
    check(events(hl).count == 2, "another batch with nothing pending: nothing written")
    // an MCP tool's input with a real agent_id key, after the event's name: the session's batch still clears
    let ask = payload(["session_id": "main", "cwd": "/w", "notification_type": "permission_prompt"])
    _ = run(helper, [hl, "Notification"], input: ask)
    let mcp = #"{"session_id":"main","cwd":"/w","hook_event_name":"PostToolBatch","tool_calls":[{"tool_input":{"x":1,"agent_id":"a-9"}}]}"#
    _ = run(helper, [hl, "PostToolBatch"], input: mcp)
    check(events(hl).count == 4 && events(hl).last?.kind == .clear, "agent_id inside a tool's input, after the event's name: cleared")
    // the event's name not within the first 4 KB: nothing cleared, the mark kept
    _ = run(helper, [hl, "Notification"], input: ask)
    let late = #"{"session_id":"main","cwd":"/w","pad":""# + String(repeating: "p", count: 5000) + #"","hook_event_name":"PostToolBatch"}"#
    _ = run(helper, [hl, "PostToolBatch"], input: late)
    check(events(hl).count == 5 && fm.fileExists(atPath: Waiting.pending(hl) + "/main"), "no event name in the first 4 KB: nothing cleared, still pending")
    // a wait refreshes its mark's time (the hourly sweep never takes a live one)
    let markPath = Waiting.pending(hl) + "/main"
    try? fm.setAttributes([.modificationDate: Date().addingTimeInterval(-7200)], ofItemAtPath: markPath)
    _ = run(helper, [hl, "Notification"], input: ask)
    let markTime = (try? fm.attributesOfItem(atPath: markPath)[.modificationDate] as? Date) ?? .distantPast
    check(Date().timeIntervalSince(markTime) < 60, "a new ask refreshes the mark's time")
    // the mark comes before the line: with the line refused (the log a folder), the session is marked all the same
    let dirLog = home + "/App Support/logs/folder.log"
    try? fm.removeItem(atPath: dirLog); try? fm.removeItem(atPath: Waiting.pending(dirLog))
    mkdir(dirLog)
    check(run(helper, [dirLog, "Notification"], input: ask).status == 0 && fm.fileExists(atPath: Waiting.pending(dirLog) + "/main"),
          "the mark is made before the line (a line that fails still leaves it)")
    try? fm.removeItem(atPath: dirLog); try? fm.removeItem(atPath: Waiting.pending(dirLog))

    // a Stop whose input is larger than 256 KB, its background tasks last: still paused
    try? fm.removeItem(atPath: hl)
    let big = #"{"session_id":"big","cwd":"/w","last_assistant_message":""# + String(repeating: "x", count: 400_000) + #"","background_tasks":[{"id":"b"}]}"#
    _ = run(helper, [hl, "Stop"], input: big)
    check(events(hl).map(\.kind) == [.wait(.paused)], "a 400 KB Stop with background tasks: paused")

    // the app gone: nothing at all; there: written
    try? fm.removeItem(atPath: hl)
    let appDir = home + "/Applications/Sample.app"
    mkdir(appDir)
    _ = run(helper, [hl, "Stop", appDir], input: payload(["session_id": "with-app"]))
    _ = run(helper, [hl, "Stop", home + "/Applications/Gone.app"], input: payload(["session_id": "no-app"]))
    check(events(hl).map(\.session) == ["with-app"], "the app there: a line; the app gone: nothing")
    check(Waiting.command(helper: "/h", log: "/l", event: "Stop", app: "/Applications/A B.app") == "[ -x '/h' ] && '/h' '/l' Stop '/Applications/A B.app'; exit 0",
          "the command names the app")

    // a log past its cap: nothing appended
    write(hl, String(repeating: "\n", count: Waiting.logCap))
    _ = run(helper, [hl, "Stop"], input: payload(["session_id": "capped"]))
    check((try? fm.attributesOfItem(atPath: hl)[.size] as? Int) == Waiting.logCap, "a log at its cap: nothing appended")
    try? fm.removeItem(atPath: hl)

    // a folder with tabs, newlines and %, and one far too long: escaped, cut at the front, the line still short
    try? fm.removeItem(atPath: hl)
    let odd = "/Users/sample/a\tb\nc%d/my app"
    let long = "/" + String(repeating: "deep/", count: 120) + "tail-dir"
    _ = run(helper, [hl, "Stop"], input: payload(["session_id": "s-odd", "cwd": odd]))
    _ = run(helper, [hl, "Stop"], input: payload(["session_id": "s-long", "cwd": long]))
    _ = run(helper, [hl, "Stop"], input: payload(["session_id": "s-nocwd"]))
    let oe = events(hl)
    check(oe.count == 3 && oe[0].cwd == odd, "tabs, newlines and % in a folder: escaped and back: \(oe.first?.cwd.debugDescription ?? "")")
    check(oe.count == 3 && oe[1].cwd.hasPrefix("…") && oe[1].cwd.hasSuffix("/tail-dir") && text(hl).utf8.count < 3 * 512,
          "a very long folder: cut at the front, its last name kept")
    let real = { (p: String) in URL(fileURLWithPath: p).resolvingSymlinksInPath().path }
    check(oe.count == 3 && real(oe[2].cwd) == real(home), "no cwd in the payload: the hook's own folder")
    check(Waiting.Row(session: "s", reason: .finished, since: t0, cwd: oe.count == 3 ? oe[1].cwd : "").folder == "tail-dir", "the row's folder name")

    // nowhere to write, or a link where the log is: exit 0, nothing written through
    check(run(helper, [home + "/no such folder/x.log", "Stop"], input: payload(base)).status == 0, "no log folder: exit 0")
    let linkTarget = home + "/elsewhere.txt"
    write(linkTarget, "mine\n")
    try? fm.removeItem(atPath: hl)
    try? fm.createSymbolicLink(atPath: hl, withDestinationPath: linkTarget)
    check(run(helper, [hl, "Stop"], input: payload(base)).status == 0 && text(linkTarget) == "mine\n", "a link for a log: nothing written through it")
    try? fm.removeItem(atPath: hl)
    check(run(helper, [], input: "").status == 0, "no arguments: exit 0")

    // the command as Claude Code runs it, with sh: the helper there, then gone (an app moved or deleted)
    let cmd = Waiting.command(helper: helper, log: hl, event: "Stop")
    let r1 = run("/bin/sh", ["-c", cmd], input: payload(base))
    check(r1.status == 0 && r1.out.isEmpty && events(hl).count == 1, "the command through sh: one line, nothing printed")
    let goneHelper = home + "/Moved Away/waiting-hook"
    let r2 = run("/bin/sh", ["-c", Waiting.command(helper: goneHelper, log: hl, event: "Stop")], input: payload(base))
    check(r2.status == 0 && r2.out.isEmpty && events(hl).count == 1, "the helper gone: exit 0, nothing printed, nothing written")

    // forty at once: every line whole
    try? fm.removeItem(atPath: hl)
    var ps: [Process] = []
    for n in 0..<40 {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: helper)
        p.arguments = [hl, n % 2 == 0 ? "Stop" : "Notification"]
        p.environment = ["PATH": "/usr/bin:/bin", "CLAUDE_CODE_SESSION_ID": "c-\(n)", "CLAUDE_PID": String(1000 + n)]
        let i = Pipe()
        p.standardInput = i; p.standardOutput = FileHandle.nullDevice; p.standardError = FileHandle.nullDevice
        if (try? p.run()) != nil {
            try? i.fileHandleForWriting.write(contentsOf: Data(payload(["cwd": "/w/p-\(n)/" + String(repeating: "x", count: 200),
                                                                         "notification_type": "permission_prompt"]).utf8))
            try? i.fileHandleForWriting.close()
            ps.append(p)
        }
    }
    ps.forEach { $0.waitUntilExit() }
    let lines = text(hl).split(separator: "\n", omittingEmptySubsequences: false).dropLast()
    let parsed = lines.compactMap { Waiting.Event.parse($0) }
    check(lines.count == 40 && parsed.count == 40 && Set(parsed.map(\.session)).count == 40, "forty at once: forty whole lines (\(lines.count), \(parsed.count) read)")
    check(text(hl).hasSuffix("\n"), "the log ends on a whole line")
}

// ============ 7. a line ============
do {
    let e = Waiting.Event(time: at(0), hook: "Notification", kind: .wait(.needsPermission), session: "abc-1_2", pid: 77, attended: false, cwd: "/a\tb%c\nd\r")
    check(Waiting.Event.parse(e.line) == e, "a line and back")
    check(e.line == "w1\t1796000000000\tNotification\tneedsPermission\tabc-1_2\t77\t0\t/a%09b%25c%0Ad%0D", "the line's form")
    let ok = "w1\t1796000000000\tStop\tfinished\ts\t\t\t/w"
    check(Waiting.Event.parse(ok)?.pid == nil && Waiting.Event.parse(ok)?.attended == nil, "pid and attended may be empty")
    for (bad, why) in [("w2\t1796000000000\tStop\tfinished\ts\t\t\t/w", "another version"),
                       ("w1\t1796000000000\tStop\tfinished\ts\t\t/w", "a field short"),
                       ("w1\tsoon\tStop\tfinished\ts\t\t\t/w", "no time"),
                       ("w1\t1796000000000\tStop\tdone\ts\t\t\t/w", "an unknown reason"),
                       ("w1\t1796000000000\tSto p\tfinished\ts\t\t\t/w", "an odd event name"),
                       ("w1\t1796000000000\tStop\tfinished\t\t\t\t/w", "no session"),
                       ("w1\t1796000000000\tStop\tfinished\ts/../x\t\t\t/w", "a session with a slash"),
                       ("w1\t1796000000000\tStop\tfinished\ts\t0\t\t/w", "pid 0"),
                       ("w1\t1796000000000\tStop\tfinished\ts\t-5\t\t/w", "a negative pid"),
                       ("w1\t1796000000000\tStop\tfinished\ts\t\t\t/" + String(repeating: "x", count: 520), "a line too long")] {
        check(Waiting.Event.parse(bad) == nil, "refused: \(why)")
    }
    check(Waiting.Event.unescape("100%") == "100%" && Waiting.Event.unescape("%zz%4") == "%zz%4" && Waiting.Event.unescape("%e2%80%a6x") == "…x",
          "a % that isn't an escape stays as it is")
    check(Waiting.Event.unescape("%ff") == "\u{FFFD}", "a byte that isn't UTF-8: replaced")
    let r = Waiting.Row(session: "s", reason: .question, since: t0, cwd: "/Users/sample/docs-site/")
    check(r.folder == "docs-site" && r.id == "s question", "a row's folder name and id")
    check(Waiting.Row(session: "s", reason: .finished, since: t0, cwd: "/").folder == "/" && Waiting.Row(session: "s", reason: .finished, since: t0).folder == "",
          "the top folder, and none")
    check(Waiting.Reason.allCases.filter(\.needsYou) == [.needsPermission, .question], "only a permission and a question need you")
}

// ============ 8. the reducer: every sequence ============
func ev(_ s: Double, _ kind: Waiting.Event.Kind, _ session: String = "s1", pid: Int32? = 100, hook: String = "Notification") -> Waiting.Event {
    Waiting.Event(time: at(s), hook: hook, kind: kind, session: session, pid: pid, cwd: "/w/" + session)
}
func reduce(_ es: [Waiting.Event], now: Double = 100, look: (Waiting.Row) -> Waiting.Look = { _ in .unknown }) -> [Waiting.Row] {
    var st = Waiting.State()
    st.apply(es)
    return st.rows(now: at(now), look: look)
}
do {
    check(reduce([ev(0, .wait(.needsPermission))]).map(\.reason) == [.needsPermission], "an ask: a row")
    check(reduce([ev(0, .wait(.needsPermission)), ev(5, .clear, hook: "PostToolBatch")]).isEmpty, "ask, then the batch done: cleared")
    // ask, deny: the turn ends (finished), then the next prompt clears it
    let deny = [ev(0, .wait(.needsPermission)), ev(8, .wait(.finished), hook: "Stop")]
    check(reduce(deny).map(\.reason) == [.finished] && reduce(deny).first?.since == at(8), "ask, then denied: finished from then")
    check(reduce(deny + [ev(20, .clear, hook: "UserPromptSubmit")]).isEmpty, "the next prompt: cleared")
    // a turn done with background tasks: paused, then finished
    check(reduce([ev(0, .wait(.paused), hook: "Stop")]).map(\.reason) == [.paused] && !Waiting.Reason.paused.needsYou, "background tasks: paused, not needing you")
    check(reduce([ev(0, .wait(.paused), hook: "Stop"), ev(30, .wait(.finished), hook: "Stop")]).map(\.reason) == [.finished], "then finished")
    check(reduce([ev(0, .wait(.failed), hook: "StopFailure")]).map(\.reason) == [.failed], "a turn ended on an error: failed")
    // the same ask told twice: one row, since the first
    let twice = reduce([ev(0, .wait(.needsPermission)), ev(9, .wait(.needsPermission))])
    check(twice.count == 1 && twice[0].since == at(0), "the same wait told twice: one row, since the first")
    // a line landing late: older than a clear, ignored; newer, shown
    check(reduce([ev(10, .clear), ev(9, .wait(.needsPermission))]).isEmpty, "a wait older than a clear (landing late): ignored")
    check(reduce([ev(10, .clear), ev(11, .wait(.question))]).map(\.reason) == [.question], "a wait after a clear: shown")
    check(reduce([ev(10, .wait(.question)), ev(9, .clear)]).count == 1, "a clear older than the wait: the wait stays")
    check(reduce([ev(10, .wait(.finished)), ev(9, .wait(.needsPermission))]).map(\.reason) == [.finished], "an older wait of another reason: the newer kept")
    // sessions apart; the longest waiting first
    let many = reduce([ev(30, .wait(.question), "b"), ev(10, .wait(.needsPermission), "a"), ev(20, .wait(.finished), "c"), ev(40, .clear, "c")])
    check(many.map(\.session) == ["a", "b"], "each session its own row, the longest waiting first, a clear only its own")
    // expiry
    check(reduce([ev(0, .wait(.needsPermission))], now: 3599).count == 1 && reduce([ev(0, .wait(.needsPermission))], now: 3600).isEmpty, "an hour: gone")
    // crash: no SessionEnd, the pid gone
    check(reduce([ev(0, .wait(.needsPermission))], look: { _ in Waiting.Look(gone: true) }).isEmpty, "the process gone without a word: cleared")
    check(reduce([ev(0, .wait(.needsPermission)), ev(3, .clear, hook: "SessionEnd")]).isEmpty, "SessionEnd: cleared")

    // Claude Code's status, written after the row began, decides; written before, it says nothing
    func status(_ st: Waiting.SessionFile.Status?, at s: Double, id: String? = "s1") -> (Waiting.Row) -> Waiting.Look {
        { _ in Waiting.Look(file: Waiting.SessionFile(sessionId: id, status: st), written: at(s)) }
    }
    let ask = [ev(10, .wait(.needsPermission))], done = [ev(10, .wait(.finished), hook: "Stop")]
    check(reduce(ask, look: status(.busy, at: 12)).isEmpty, "approved: busy since, cleared before the batch is done")
    check(reduce(ask, look: status(.busy, at: 4)).count == 1, "busy written before the ask: says nothing")
    check(reduce(ask, look: status(.waiting, at: 12)).count == 1, "waiting: kept")
    check(reduce(ask, look: status(.idle, at: 12)).isEmpty, "idle while it asked: the ask is gone")
    check(reduce(done, look: status(.idle, at: 12)).count == 1, "idle after finishing: kept")
    check(reduce(done, look: status(.busy, at: 12)).isEmpty, "finished, then busy: a new turn")
    check(reduce(ask, look: status(.shell, at: 12)).count == 1 && reduce(ask, look: status(.other("thinking"), at: 12)).count == 1, "a status it doesn't know: kept")
    check(reduce(ask, look: status(.waiting, at: 12, id: "other")).isEmpty, "another session in that process: cleared")
    check(reduce(ask, look: status(nil, at: 12, id: nil)).count == 1, "a status file saying nothing: kept")

    // settle forgets what it drops; old clears forgotten after an hour
    var st = Waiting.State()
    st.apply([ev(0, .wait(.needsPermission)), ev(1, .clear, "z")])
    _ = st.settle(now: at(10), look: { _ in Waiting.Look(gone: true) })
    check(st.bySession.isEmpty, "settled: a dropped row forgotten")
    _ = st.settle(now: at(4000), look: { _ in .unknown })
    check(st.cleared.isEmpty, "clears older than an hour forgotten")
}

// ============ 9. Claude Code's status file, read tolerantly ============
do {
    func d(_ s: String) -> Waiting.SessionFile? { Waiting.SessionFile.decode(Data(s.utf8)) }
    check(d(#"{"sessionId":"s1","procStart":"Mon 9:41","status":"waiting","waitingFor":"permission","statusUpdatedAt":1796000005000,"entrypoint":"claude-desktop","extra":[1]}"#)
          == Waiting.SessionFile(sessionId: "s1", status: .waiting, waitingFor: "permission", updatedAt: at(5), entrypoint: "claude-desktop"),
          "every field, statusUpdatedAt in ms, the entrypoint")
    check(d(#"{"entrypoint":7}"#)?.entrypoint == nil, "an entrypoint that isn't text: ignored")
    check(d(#"{"status":"BUSY"}"#) == Waiting.SessionFile(status: .busy), "case")
    check(d(#"{"status":"napping"}"#)?.status == .other("napping"), "a status it doesn't know: kept as it is")
    check(d(#"{"sessionId":7,"status":3,"waitingFor":{"a":1},"statusUpdatedAt":true}"#) == Waiting.SessionFile(), "wrong kinds: ignored")
    check(d(#"{"statusUpdatedAt":"1796000005000"}"#) == Waiting.SessionFile() && d(#"{"statusUpdatedAt":-4}"#) == Waiting.SessionFile(),
          "statusUpdatedAt as text or below zero: ignored")
    check(d("{}") == Waiting.SessionFile(), "empty: nothing said")
    check(d("[]") == nil && d("nope") == nil && d("") == nil, "not an object: nil")

    let f = profile(".claude-sessions")
    mkdir(f.path + "/sessions")
    var alive: Set<Int32> = [100, 200, 300]
    let ss = Waiting.Sessions(folder: f, alive: { alive.contains($0) })
    let row = { (pid: Int32?) in Waiting.Row(session: "s1", reason: .needsPermission, since: t0, pid: pid) }
    check(ss.look(row(nil)) == .unknown, "no pid: unknown")
    check(ss.look(row(999)) == Waiting.Look(gone: true), "a pid that's gone: gone")
    check(ss.look(row(100)) == .unknown, "no status file ever seen: unknown, kept")
    write(f.path + "/sessions/100.json", #"{"sessionId":"s1","status":"busy"}"#)
    let l = ss.look(row(100))
    check(l.file?.status == .busy && l.written != nil && !l.gone, "a status file: read, with when it was written")
    // statusUpdatedAt over the file's modification time: the file rewritten now, its status set before the row began
    write(f.path + "/sessions/100.json", #"{"sessionId":"s1","status":"busy","statusUpdatedAt":1795999990000}"#)
    let l2 = ss.look(row(100))
    check(l2.written == at(-10) && Waiting.keeps(row(100), now: at(1), look: l2), "statusUpdatedAt decides when the status was set: before the row, so kept")
    write(f.path + "/sessions/100.json", #"{"sessionId":"s1","status":"busy","statusUpdatedAt":1796000002000}"#)
    check(!Waiting.keeps(row(100), now: at(3), look: ss.look(row(100))), "set busy after the row began: dropped")
    try? fm.removeItem(atPath: f.path + "/sessions/100.json")
    check(ss.look(row(100)) == Waiting.Look(gone: true), "a status file seen, then gone: the session ended")
    try? fm.createSymbolicLink(atPath: f.path + "/sessions/200.json", withDestinationPath: home + "/elsewhere.txt")
    check(ss.look(row(200)) == .unknown, "a link for a status file: not followed")
    write(f.path + "/sessions/300.json", String(repeating: " ", count: Waiting.SessionFile.max + 1))
    check(ss.look(row(300)) == .unknown, "an oversized status file: not read")
    alive.remove(300)
    check(ss.look(row(300)).gone, "its process gone: gone")
    check(Waiting.isAlive(getpid()) && !Waiting.isAlive(0) && !Waiting.isAlive(-1), "the process check: this one is there; 0 and -1 never are")
}

// ============ 10. the log: from where it stopped, partial lines, rotation ============
do {
    let dir = home + "/logs"
    try? fm.removeItem(atPath: dir)
    mkdir(dir)
    let p = dir + "/p.log"
    func append(_ s: String) {
        if !fm.fileExists(atPath: p) { fm.createFile(atPath: p, contents: nil) }
        let h = FileHandle(forWritingAtPath: p)!
        h.seekToEndOfFile(); h.write(Data(s.utf8)); h.closeFile()
    }
    func line(_ n: Int, _ kind: Waiting.Event.Kind = .wait(.finished)) -> String {
        Waiting.Event(time: at(Double(n)), hook: "Stop", kind: kind, session: "s\(n)", cwd: "/w").line + "\n"
    }
    let lg = Waiting.Log(path: p, rotateAt: 2048)
    check(lg.read().isEmpty, "no log yet: nothing")
    append(line(1) + line(2))
    check(lg.read().map(\.session) == ["s1", "s2"], "the lines")
    check(lg.read().isEmpty, "read again: nothing new")
    let l3 = line(3)
    append(String(l3.dropLast(10)))
    check(lg.read().isEmpty, "a part of a line: held")
    append(String(l3.suffix(10)) + "garbage\n" + String(repeating: "x", count: 900) + "\n" + line(4))
    check(lg.read().map(\.session) == ["s3", "s4"], "the line completed; garbage and an overlong line skipped")

    // past rotateAt: renamed to .1, read to its end, a new one begun by the next line
    var n = 5
    while (try? fm.attributesOfItem(atPath: p)[.size] as? Int) ?? 0 < 2048 { append(line(n)); n += 1 }
    let got = lg.read().map(\.session)
    check(got.first == "s5" && got.count == n - 5, "the lines up to the rotation: \(got.count)")
    check(!fm.fileExists(atPath: p) && fm.fileExists(atPath: p + ".1"), "rotated: the log is now .1")
    append(line(500))
    check(lg.read().map(\.session) == ["s500"], "the new log read from its start")
    // a launch: .1 and the log both read
    let again = Waiting.Log(path: p, rotateAt: 2048).read().map(\.session)
    check(again.first == "s1" && again.last == "s500" && again.count == n, "a new reader (a launch): .1, then the log: \(again.count) of \(n)")
    // replaced by someone else: the new one read
    try? fm.removeItem(atPath: p)
    append(line(600))
    check(lg.read().map(\.session) == ["s600"], "the log replaced: the new one read")
}

// ============ 11. the board: a profile's rows, what to tell the person ============
do {
    let f = profile(".claude-board")
    mkdir(f.path + "/sessions")
    let p = home + "/logs/board.log"
    try? fm.removeItem(atPath: p)
    var clock = at(1000)
    var alive: Set<Int32> = [11, 12, 13]
    func append(_ e: Waiting.Event) {
        if !fm.fileExists(atPath: p) { fm.createFile(atPath: p, contents: nil) }
        let h = FileHandle(forWritingAtPath: p)!
        h.seekToEndOfFile(); h.write(Data((e.line + "\n").utf8)); h.closeFile()
    }
    // waiting before the launch: one for ten minutes, one for a minute
    append(Waiting.Event(time: at(400), hook: "Notification", kind: .wait(.needsPermission), session: "old", pid: 11, cwd: "/w/billing"))
    append(Waiting.Event(time: at(940), hook: "Notification", kind: .wait(.question), session: "new", pid: 12, cwd: "/w/docs-site"))
    let b = Waiting.Board(log: p, folder: f, now: { clock }, alive: { alive.contains($0) })
    var u = b.refresh()
    check(u.rows.map(\.folder) == ["billing", "docs-site"], "the rows, the longest waiting first")
    check(u.arrived.map(\.session) == ["new"], "at launch: only the one younger than two minutes is told")
    clock = at(1010)
    u = b.refresh()
    check(u.rows.count == 2 && u.arrived.isEmpty, "nothing new: nothing told again")
    append(Waiting.Event(time: at(1015), hook: "Stop", kind: .wait(.finished), session: "third", pid: 13, cwd: "/w/api-server"))
    clock = at(1020)
    u = b.refresh()
    check(u.arrived.map(\.id) == ["third finished"], "a new one: told")
    // answered: cleared; asked again: told again
    append(Waiting.Event(time: at(1030), hook: "PostToolBatch", kind: .clear, session: "new", pid: 12))
    clock = at(1031)
    u = b.refresh()
    check(u.rows.map(\.session) == ["old", "third"], "answered: gone")
    append(Waiting.Event(time: at(1040), hook: "Notification", kind: .wait(.question), session: "new", pid: 12, cwd: "/w/docs-site"))
    clock = at(1041)
    check(b.refresh().arrived.map(\.session) == ["new"], "asked again: told again")
    // answered and asked again between two refreshes: the same id, a new time, told again
    append(Waiting.Event(time: at(1042), hook: "PostToolBatch", kind: .clear, session: "new", pid: 12))
    append(Waiting.Event(time: at(1043), hook: "Notification", kind: .wait(.question), session: "new", pid: 12, cwd: "/w/docs-site"))
    clock = at(1044)
    check(b.refresh().arrived.map(\.session) == ["new"], "answered and asked again between refreshes: told again")
    // where a session runs, from its status file (set before the row, so it decides nothing else); none: nil
    write(f.path + "/sessions/12.json", #"{"sessionId":"new","status":"waiting","statusUpdatedAt":1796001000000,"entrypoint":"claude-desktop"}"#)
    clock = at(1045)
    let withEntry = b.refresh().rows
    check(withEntry.first { $0.session == "new" }?.entrypoint == "claude-desktop" && withEntry.first { $0.session == "third" }?.entrypoint == nil,
          "a row names where its session runs when the status file says; nil otherwise")
    check(!b.refresh().arrived.contains { $0.session == "new" }, "learning the entrypoint isn't a new arrival")
    // a crash: the pid gone
    alive.remove(11)
    clock = at(1050)
    check(b.refresh().rows.map(\.session) == ["third", "new"], "a session that died: gone")
    // the helper's pending marks: a session that left no word goes after an hour; a waiting one's stays
    let marks = Waiting.pending(p)
    mkdir(marks)
    for s in ["third", "crashed", "fresh"] { write(marks + "/" + s, "") }
    let old = Date(timeIntervalSince1970: at(1050).timeIntervalSince1970 - 4000)
    for s in ["third", "crashed"] { try? fm.setAttributes([.modificationDate: old], ofItemAtPath: marks + "/" + s) }
    try? fm.setAttributes([.modificationDate: at(1040)], ofItemAtPath: marks + "/fresh")
    clock = at(1200)
    _ = b.refresh()
    check(((try? fm.contentsOfDirectory(atPath: marks)) ?? []).sorted() == ["fresh", "third"], "an hour-old mark without a row: gone; a row's, and a young one: kept")
    // an hour on: all gone
    clock = at(5000)
    check(b.refresh().rows.isEmpty, "an hour on: nothing")
}

print("waiting: \(passed) passed, \(failed) failed")
exit(failed == 0 ? 0 : 1)
