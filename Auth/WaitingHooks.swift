// ClaudeAuth · Waiting on you, the hooks: the helper Claude Code runs, the entries that run it in a profile's
// settings.json, and whether that profile's settings let hooks run at all.
//
// The helper is a small zsh script the app writes where it likes (its path is the app's) and names in each entry, with
// the profile's log: `[ -x '<helper>' ] && '<helper>' '<log>' <Event>; exit 0`, so a moved or deleted app leaves a hook
// that does nothing and fails nothing. The helper appends one line under 512 bytes with one write (O_APPEND) and exits 0;
// it prints nothing (a UserPromptSubmit hook's output would reach the model), asks nothing and posts no notification.
//
// The entries are the app's own matcher groups, appended after the user's: Notification, UserPromptSubmit and
// PostToolBatch run in the background (async); Stop, StopFailure and SessionEnd wait for it, a second at most. Removing
// takes out exactly the entries naming that helper (in groups of their own, or one by one from a group someone edited),
// and an event list or the hooks object left empty with them; the user's own hooks are never replaced or reordered.

import Foundation

extension Waiting {
    /// One hook entry the app adds.
    public struct Hook: Equatable {
        public let event: String
        /// Run in the background (Claude Code doesn't wait for it).
        public let async: Bool
        /// Claude Code's limit for it, in seconds.
        public let timeout: Int?
    }

    public static let hooks: [Hook] = [
        Hook(event: "Notification", async: true, timeout: nil),
        Hook(event: "UserPromptSubmit", async: true, timeout: nil),
        Hook(event: "PostToolBatch", async: true, timeout: nil),
        Hook(event: "Stop", async: false, timeout: 1),
        Hook(event: "StopFailure", async: false, timeout: 1),
        Hook(event: "SessionEnd", async: false, timeout: 1),
    ]

    /// The helper: `helper <log> <Event>`, the hook's JSON on its input. Notification: permission_prompt and
    /// worker_permission_prompt are needsPermission; elicitation_dialog, elicitation_url_dialog and agent_needs_input are
    /// question; anything else (idle_prompt among them) writes nothing. Stop is finished, or paused while background_tasks
    /// isn't empty; StopFailure is failed; UserPromptSubmit, PostToolBatch and SessionEnd clear. The session from
    /// CLAUDE_CODE_SESSION_ID (else the payload's session_id), the pid from CLAUDE_PID, attended from
    /// CLAUDE_CODE_SESSION_ATTENDED, the folder from the payload's cwd (else the hook's own), the time its own. The payload
    /// is read only for those fields (by plutil, at most 256 KB) and never kept.
    public static let helperScript = #"""
        #!/bin/zsh -f
        # Waiting on you: one line per Claude Code hook event, appended to the log named first. It prints nothing, asks
        # nothing, posts no notification and exits 0 whatever happens. A line holds the event, its reason, the session,
        # the pid, whether a person is attached, the folder and the time; never a message, a prompt, a tool's input, an
        # answer or a transcript's path.
        exec >/dev/null 2>&1
        umask 077
        export LC_ALL=C
        log=$1 hook=${2//[^A-Za-z]/}
        if [[ -z $log || -z $hook || -L $log ]]; then cat; exit 0; fi
        sid=${CLAUDE_CODE_SESSION_ID-}
        payload=
        case $hook in
          Notification|Stop|StopFailure) payload=$(head -c 262144) ;;
          *) [[ -n $sid ]] || payload=$(head -c 262144) ;;
        esac
        cat
        field() { print -rn -- "$payload" | /usr/bin/plutil -extract "$1" "${2:-raw}" -o - - }
        [[ -n $sid ]] || sid=$(field session_id)
        sid=${sid//[^A-Za-z0-9_-]/}; sid=${sid[1,64]}
        [[ -n $sid ]] || exit 0
        case $hook in
          Notification)
            case $(field notification_type) in
              permission_prompt|worker_permission_prompt) what=needsPermission ;;
              elicitation_dialog|elicitation_url_dialog|agent_needs_input) what=question ;;
              *) exit 0 ;;
            esac ;;
          Stop)
            case $(field background_tasks json) in
              ''|'[]'|'{}') what=finished ;;
              *) what=paused ;;
            esac ;;
          StopFailure) what=failed ;;
          UserPromptSubmit|PostToolBatch|SessionEnd) what=clear ;;
          *) exit 0 ;;
        esac
        cwd=
        if [[ $what != clear ]]; then cwd=$(field cwd); [[ -n $cwd ]] || cwd=$PWD; fi
        cwd=${cwd//\%/%25}; cwd=${cwd//$'\t'/%09}; cwd=${cwd//$'\n'/%0A}; cwd=${cwd//$'\r'/%0D}
        (( ${#cwd} <= 320 )) || cwd=$'\xe2\x80\xa6'${cwd[-317,-1]}
        pid=${CLAUDE_PID-}; pid=${pid//[^0-9]/}; pid=${pid[1,10]}
        case ${CLAUDE_CODE_SESSION_ATTENDED-} in 1|true) att=1 ;; 0|false) att=0 ;; *) att= ;; esac
        zmodload zsh/datetime 2>/dev/null
        t=${EPOCHREALTIME-}; ms=${t%%.*}${${t#*.}[1,3]}
        [[ $ms == <1000000000000-> ]] || ms=$(( $(date +%s) * 1000 ))
        print -r -- "w1"$'\t'"$ms"$'\t'"$hook"$'\t'"$what"$'\t'"$sid"$'\t'"$pid"$'\t'"$att"$'\t'"$cwd" >> $log
        exit 0

        """#

    /// Writes the helper: made new, owner only, runnable, never through a link. False when it couldn't be.
    public static func writeHelper(to url: URL) -> Bool {
        SignInScript.write(Data(helperScript.utf8), to: url, mode: 0o700)
    }

    /// The command of one entry: the helper only while it is there to run, and a success always.
    public static func command(helper: String, log: String, event: String) -> String {
        "\(tag(helper)) && \(SignInScript.q(helper)) \(SignInScript.q(log)) \(event); exit 0"
    }

    /// The start every one of the helper's commands has: how its entries are known again.
    static func tag(_ helper: String) -> String { "[ -x \(SignInScript.q(helper)) ]" }

    /// The matcher group added for one hook.
    static func group(_ h: Hook, helper: String, log: String) -> ClaudeSettings.Value {
        var entry: [ClaudeSettings.Value.Member] = [.init("type", .string("command")),
                                                    .init("command", .string(command(helper: helper, log: log, event: h.event)))]
        if h.async { entry.append(.init("async", .bool(true))) }
        if let t = h.timeout { entry.append(.init("timeout", .int(t))) }
        return .object([.init("hooks", .array([.object(entry)]))])
    }

    /// Exactly what is added to settings.json, as JSON (for an approval's Details, read only).
    public static func details(helper: String, log: String) -> String {
        let v = ClaudeSettings.Value.object([.init("hooks", .object(hooks.map { .init($0.event, .array([group($0, helper: helper, log: log)])) }))])
        return String(decoding: JSONText.render(v, indent: [], unit: Array("  ".utf8), nl: [0x0A]), as: UTF8.self)
    }

    /// One of the helper's hook entries.
    static func isOurs(_ helper: String) -> (Any) -> Bool {
        let t = tag(helper)
        return { (($0 as? [String: Any])?["command"] as? String)?.hasPrefix(t) ?? false }
    }

    /// A matcher group of the helper's entries only.
    static func isOurGroup(_ helper: String) -> (Any) -> Bool {
        let ours = isOurs(helper)
        return { g in
            guard let list = (g as? [String: Any])?["hooks"] as? [Any], !list.isEmpty else { return false }
            return list.allSatisfy(ours)
        }
    }

    /// Every entry is there as it would be added now.
    public static func installed(helper: String, log: String, folder: AuthFolder) -> Bool {
        guard let o = try? ClaudeSettings(folder: folder).value(), let all = o["hooks"] as? [String: Any] else { return false }
        return hooks.allSatisfy { h in
            let want = group(h, helper: helper, log: log).foundation as AnyObject
            return (all[h.event] as? [Any])?.contains { want.isEqual($0) } ?? false
        }
    }

    /// The edits that take out the helper's entries, as the file is now: entries in groups with someone else's first
    /// (their group kept), then groups of its own, each event list and the hooks object pruned when left empty.
    static func removals(_ helper: String, _ o: [String: Any]?) -> [ClaudeSettings.Edit] {
        guard let all = o?["hooks"] as? [String: Any] else { return [] }
        let ours = isOurs(helper), ourGroup = isOurGroup(helper)
        var mixed: [ClaudeSettings.Edit] = [], whole: [ClaudeSettings.Edit] = []
        for event in all.keys.sorted() {
            guard let groups = all[event] as? [Any] else { continue }
            for (i, g) in groups.enumerated() where !ourGroup(g) {
                if ((g as? [String: Any])?["hooks"] as? [Any])?.contains(where: ours) ?? false {
                    mixed.append(.remove(["hooks", .key(event), .index(i), "hooks"], where: ours, prune: false))
                }
            }
            if groups.contains(where: ourGroup) { whole.append(.remove(["hooks", .key(event)], where: ourGroup, prune: true)) }
        }
        return mixed + whole
    }

    /// The change that adds the entries (any older ones of this helper taken out first), planned, nothing written. Empty
    /// when they are there already.
    public static func planInstall(helper: String, log: String, folder: AuthFolder) throws -> ClaudeSettings.Change {
        let s = ClaudeSettings(folder: folder)
        if installed(helper: helper, log: log, folder: folder) { return try s.plan([]) }
        let adds = hooks.map { ClaudeSettings.Edit.append(["hooks", .key($0.event)], group($0, helper: helper, log: log)) }
        return try s.plan(removals(helper, try s.value()) + adds)
    }

    /// The change that takes out exactly the helper's entries, planned, nothing written.
    public static func planRemove(helper: String, folder: AuthFolder) throws -> ClaudeSettings.Change {
        let s = ClaudeSettings(folder: folder)
        return try s.plan(removals(helper, try s.value()))
    }

    /// Plans and writes the entries (after a backup of the file as it was, when there was one): the change written.
    @discardableResult
    public static func install(helper: String, log: String, folder: AuthFolder, backup: URL?) throws -> ClaudeSettings.Change {
        let c = try planInstall(helper: helper, log: log, folder: folder)
        try ClaudeSettings(folder: folder).apply(c, backup: backup)
        return c
    }

    /// Plans and writes the removal: the change written.
    @discardableResult
    public static func remove(helper: String, folder: AuthFolder, backup: URL?) throws -> ClaudeSettings.Change {
        let c = try planRemove(helper: helper, folder: folder)
        try ClaudeSettings(folder: folder).apply(c, backup: backup)
        return c
    }

    // MARK: hooks switched off

    /// Claude Code's settings switch hooks off: `disableAllHooks` in a file, or `allowManagedHooksOnly` in the managed or
    /// the remote one (then only an administrator's hooks run).
    public enum HooksOff: Equatable { case disabled(path: String), managedOnly(path: String) }

    /// The administrator's settings file on a Mac.
    public static let managedSettings = "/Library/Application Support/ClaudeCode/managed-settings.json"

    /// The first file that switches hooks off for the profile, of the managed settings, the profile's
    /// remote-settings.json and its settings.json; those two keys only are read. nil: hooks may run.
    public static func hooksOff(folder: AuthFolder, managed: String = managedSettings) -> HooksOff? {
        let remote = (folder.path as NSString).appendingPathComponent("remote-settings.json")
        for path in [managed, remote, ClaudeSettings(folder: folder).path] {
            guard let data = RecordFile.read(path, max: ClaudeSettings.max),
                  let o = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else { continue }
            func on(_ k: String) -> Bool {
                guard let n = o[k] as? NSNumber else { return false }
                return CFGetTypeID(n) == CFBooleanGetTypeID() && n.boolValue
            }
            if on("disableAllHooks") { return .disabled(path: path) }
            if path != ClaudeSettings(folder: folder).path, on("allowManagedHooksOnly") { return .managedOnly(path: path) }
        }
        return nil
    }
}
