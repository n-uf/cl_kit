// ClaudeHooks · Waiting on you, the hooks: the helper Claude Code runs, the entries that run it in a profile's
// settings.json, and whether that profile's settings let hooks run at all.
//
// The helper is a small zsh script the app writes where it likes (its path is the app's) and names in each entry, with
// the profile's log and the app's bundle: `[ -x '<helper>' ] && '<helper>' '<log>' <Event> '<app>'; exit 0`, so a moved
// or deleted app leaves a hook that does nothing and fails nothing, and a log nobody reads stops growing at `logCap`. The helper appends one line under 512 bytes with one write (O_APPEND) and exits 0;
// it prints nothing (a UserPromptSubmit hook's output would reach the model), asks nothing and posts no notification.
//
// The entries are the app's own matcher groups, appended after the user's: Notification (its five ask kinds),
// UserPromptSubmit and PostToolBatch run in the background (async); Stop, StopFailure and SessionEnd wait for it, a second
// at most. Removing takes out exactly the entries naming that helper (in groups of their own, or one by one from a group
// someone edited), and an event list or the hooks object left empty with them; the user's own hooks are never replaced
// or reordered. Two apps on one profile each add their own entries, with their own helper and log, and remove only theirs.

import ClaudeAuth
import Foundation
import Runs

extension Waiting {
    /// One hook entry the app adds.
    public struct Hook: Equatable, Sendable {
        public let event: String
        /// Run in the background (Claude Code doesn't wait for it).
        public let async: Bool
        /// Claude Code's limit for it, in seconds.
        public let timeout: Int?
        /// Which of the event's kinds run it (nil: every one).
        public let matcher: String?
    }

    /// The Notification kinds that mean the person is asked.
    public static let askKinds = ["permission_prompt", "worker_permission_prompt", "elicitation_dialog", "elicitation_url_dialog", "agent_needs_input"]

    public static let hooks: [Hook] = [
        Hook(event: "Notification", async: true, timeout: nil, matcher: askKinds.joined(separator: "|")),
        Hook(event: "UserPromptSubmit", async: true, timeout: nil, matcher: nil),
        Hook(event: "PostToolBatch", async: true, timeout: nil, matcher: nil),
        Hook(event: "Stop", async: false, timeout: 1, matcher: nil),
        Hook(event: "StopFailure", async: false, timeout: 1, matcher: nil),
        Hook(event: "SessionEnd", async: false, timeout: 1, matcher: nil),
    ]

    /// The oldest Claude Code whose hooks this was made for (PostToolBatch, StopFailure and `async` known): an older one
    /// might not take the settings file at all, so nothing is installed for it.
    public static let minimumClaude = "2.1.326"

    /// The log's most bytes: past it the helper appends nothing (the app is gone, or not reading).
    public static let logCap = 4 << 20

    /// The folder beside the log where the helper marks a session with something pending (`<log>.pending/<session>`): a
    /// clearing event writes a line only for a marked session, so most tool batches stop there.
    public static func pending(_ log: String) -> String { log + ".pending" }

    /// The helper: `helper <log> <Event> [<app>]`, the hook's JSON on its input. Nothing at all while `<app>` (when given)
    /// isn't there. Notification: permission_prompt and worker_permission_prompt are needsPermission; elicitation_dialog,
    /// elicitation_url_dialog and agent_needs_input are question; anything else (idle_prompt among them) writes nothing.
    /// Stop is finished, or paused while background_tasks or session_crons isn't empty; StopFailure is failed;
    /// UserPromptSubmit, PostToolBatch and SessionEnd clear, only for a session marked pending, and never a subagent's
    /// batch (an agent_id among the fields before hook_event_name; a batch whose name isn't in its first 4 KB clears
    /// nothing; the session's own asks stay). A wait marks its session before its line, the mark's time refreshed. The session from CLAUDE_CODE_SESSION_ID (else the
    /// payload's session_id), the pid from CLAUDE_PID, attended from CLAUDE_CODE_SESSION_ATTENDED, the folder from the
    /// payload's cwd (else the hook's own), the time its own, taken first. The payload is read only for those fields (by
    /// plutil, and for a Stop only the keys it names; a Stop's up to 1 MB, a Notification's up to 256 KB, a clear's first 4 KB) and never kept. Past
    /// `logCap` nothing is appended.
    public static let helperScript = #"""
        #!/bin/zsh -f
        # Waiting on you: one line per Claude Code hook event, appended to the log named first. It prints nothing, asks
        # nothing, posts no notification and exits 0 whatever happens. A line holds the event, its reason, the session,
        # the pid, whether a person is attached, the folder and the time; never a message, a prompt, a tool's input, an
        # answer or a transcript's path.
        exec >/dev/null 2>&1
        umask 077
        export LC_ALL=C
        zmodload zsh/datetime 2>/dev/null
        t=${EPOCHREALTIME-}; ms=${t%%.*}${${t#*.}[1,3]}
        [[ $ms == <1000000000000-> ]] || ms=$(( $(date +%s) * 1000 ))
        log=$1 hook=${2//[^A-Za-z]/} app=${3-}
        if [[ -z $log || -z $hook || -L $log ]] || [[ -n $app && ! -d $app ]]; then cat; exit 0; fi
        zmodload -F zsh/files b:zf_rm b:zf_mkdir 2>/dev/null || { zf_rm() { /bin/rm "$@" }; zf_mkdir() { /bin/mkdir "$@" } }
        marks=$log.pending
        sid=${CLAUDE_CODE_SESSION_ID-}; sid=${sid//[^A-Za-z0-9_-]/}; sid=${sid[1,64]}
        payload=
        case $hook in
          UserPromptSubmit|PostToolBatch|SessionEnd)
            if [[ -n $sid && ! -e $marks/$sid ]]; then cat; exit 0; fi
            payload=$(head -c 4096); cat
            if [[ $hook == PostToolBatch ]]; then
              # agent_id only among the fields before the event's name (never inside a tool's input); no name seen: no clear
              [[ $payload == *'"hook_event_name":"PostToolBatch"'* ]] || exit 0
              pre=${payload%%,\"hook_event_name\":*}
              [[ $pre == *',"agent_id":"'* ]] && exit 0
            fi
            if [[ -z $sid && $payload =~ '"session_id": *"([A-Za-z0-9_-]{1,64})"' ]]; then sid=$match[1]; fi
            [[ -n $sid && -e $marks/$sid ]] || exit 0 ;;
          Stop|StopFailure) payload=$(head -c 1048576); cat ;;
          Notification) payload=$(head -c 262144); cat ;;
          *) cat; exit 0 ;;
        esac
        field() { print -rn -- "$payload" | /usr/bin/plutil -extract "$1" "${2:-raw}" -o - - }
        if [[ -z $sid ]]; then sid=$(field session_id); sid=${sid//[^A-Za-z0-9_-]/}; sid=${sid[1,64]}; fi
        [[ -n $sid ]] || exit 0
        case $hook in
          Notification)
            case $(field notification_type) in
              permission_prompt|worker_permission_prompt) what=needsPermission ;;
              elicitation_dialog|elicitation_url_dialog|agent_needs_input) what=question ;;
              *) exit 0 ;;
            esac ;;
          Stop)
            what=finished
            for key in background_tasks session_crons; do
              # plutil only for a key the input names
              [[ $payload == *\"$key\":* ]] || continue
              case $(field $key json) in
                ''|'[]'|'{}') ;;
                *) what=paused ;;
              esac
            done ;;
          StopFailure) what=failed ;;
          *) what=clear ;;
        esac
        # a wait marks its session first (a clear slipping in before its line then has the later time), its time refreshed
        if [[ $what != clear ]]; then
          [[ -d $marks ]] || zf_mkdir -p -m 700 -- $marks
          [[ -L $marks ]] || : >| $marks/$sid
        fi
        zmodload -F zsh/stat b:zstat 2>/dev/null && zstat -A size +size -- $log 2>/dev/null && (( size[1] >= 4194304 )) && exit 0
        cwd=
        if [[ $what != clear ]]; then cwd=$(field cwd); [[ -n $cwd ]] || cwd=$PWD; fi
        cwd=${cwd//\%/%25}; cwd=${cwd//$'\t'/%09}; cwd=${cwd//$'\n'/%0A}; cwd=${cwd//$'\r'/%0D}
        (( ${#cwd} <= 320 )) || cwd=$'\xe2\x80\xa6'${cwd[-317,-1]}
        pid=${CLAUDE_PID-}; pid=${pid//[^0-9]/}; pid=${pid[1,10]}
        case ${CLAUDE_CODE_SESSION_ATTENDED-} in 1|true) att=1 ;; 0|false) att=0 ;; *) att= ;; esac
        print -r -- "w1"$'\t'"$ms"$'\t'"$hook"$'\t'"$what"$'\t'"$sid"$'\t'"$pid"$'\t'"$att"$'\t'"$cwd" >> $log || exit 0
        [[ $what == clear ]] && zf_rm -f -- $marks/$sid
        exit 0

        """#

    /// Writes the helper: made new, owner only, runnable, never through a link. False when it couldn't be.
    public static func writeHelper(to url: URL) -> Bool {
        SignInScript.write(Data(helperScript.utf8), to: url, mode: 0o700)
    }

    /// The command of one entry: the helper only while it is there to run, and a success always. `app`: the app's bundle,
    /// the helper doing nothing once it is gone.
    public static func command(helper: String, log: String, event: String, app: String? = nil) -> String {
        "\(tag(helper)) && \(SignInScript.q(helper)) \(SignInScript.q(log)) \(event)\(app.map { " " + SignInScript.q($0) } ?? ""); exit 0"
    }

    /// The start every one of the helper's commands has: how its entries are known again.
    static func tag(_ helper: String) -> String { "[ -x \(SignInScript.q(helper)) ]" }

    /// The matcher group added for one hook.
    static func group(_ h: Hook, helper: String, log: String, app: String?) -> ClaudeSettings.Value {
        var entry: [ClaudeSettings.Value.Member] = [.init("type", .string("command")),
                                                    .init("command", .string(command(helper: helper, log: log, event: h.event, app: app)))]
        if h.async { entry.append(.init("async", .bool(true))) }
        if let t = h.timeout { entry.append(.init("timeout", .int(t))) }
        var group: [ClaudeSettings.Value.Member] = []
        if let m = h.matcher { group.append(.init("matcher", .string(m))) }
        group.append(.init("hooks", .array([.object(entry)])))
        return .object(group)
    }

    /// Exactly what is added to settings.json, as JSON (for an approval's Details, read only).
    public static func details(helper: String, log: String, app: String? = nil) -> String {
        let v = ClaudeSettings.Value.object([.init("hooks", .object(hooks.map {
            .init($0.event, .array([group($0, helper: helper, log: log, app: app)]))
        }))])
        return String(decoding: JSONText.render(v, indent: [], unit: Array("  ".utf8), nl: [0x0A]), as: UTF8.self)
    }

    // MARK: Claude Code's version

    /// Why the hooks aren't installed, apart from the settings file.
    public enum Refusal: Error, Equatable {
        /// Claude Code older than `minimumClaude`, or its version not known.
        case claudeTooOld(found: String?, minimum: String)

        public var reason: String {
            switch self {
            case .claudeTooOld(let found?, let minimum): return "Claude Code \(minimum) or later is needed; this one is \(found)."
            case .claudeTooOld(nil, let minimum): return "Claude Code's version couldn't be read; \(minimum) or later is needed."
            }
        }
    }

    /// The version in `claude --version`'s answer ("2.1.326 (Claude Code)"): its first dotted number, or nil.
    public static func version(in text: String) -> [Int]? {
        guard let r = text.range(of: #"[0-9]+(\.[0-9]+)+"#, options: .regularExpression) else { return nil }
        let parts = text[r].split(separator: ".").compactMap { Int($0) }
        return parts.isEmpty ? nil : parts
    }

    /// At least `minimumClaude` (nil text: not known, so no).
    public static func versionOK(_ text: String?) -> Bool {
        guard let text, let v = version(in: text), let m = version(in: minimumClaude) else { return false }
        for i in 0..<Swift.max(v.count, m.count) {
            let a = i < v.count ? v[i] : 0, b = i < m.count ? m[i] : 0
            if a != b { return a > b }
        }
        return true
    }

    /// `claude --version` on the folder (its environment, 10 s at most): its answer's first line, or nil. Blocks: call it
    /// off the main thread.
    public static func claudeVersion(claude: String, folder: AuthFolder, base: [String: String]) -> String? {
        guard let ran = Runs.Runner.run(Program(claude, ["--version"], environment: folder.environment(base, claude: claude), timeout: 10,
                                                grace: 2, keepOutput: true, outputCap: 4096, ownGroup: true)),
              ran.status == 0, !ran.stopped else { return nil }
        let line = String(decoding: ran.output, as: UTF8.self).split(separator: "\n").first.map(String.init)
        return line.flatMap { version(in: $0) == nil ? nil : $0.trimmingCharacters(in: .whitespaces) }
    }

    /// One of the helper's hook entries.
    static func isOurs(_ helper: String) -> (Any) -> Bool {
        let t = tag(helper)
        return { (($0 as? [String: Any])?["command"] as? String)?.hasPrefix(t) ?? false }
    }

    /// A matcher group of the helper's entries only.
    static func isOurGroup(_ helper: String) -> (Any) -> Bool { groupOf(isOurs(helper)) }

    /// A matcher group whose entries all match `ours` (and that has at least one).
    static func groupOf(_ ours: @escaping (Any) -> Bool) -> (Any) -> Bool {
        return { g in
            guard let list = (g as? [String: Any])?["hooks"] as? [Any], !list.isEmpty else { return false }
            return list.allSatisfy(ours)
        }
    }

    /// Every entry is there as it would be added now (compared strictly: true isn't 1).
    public static func installed(helper: String, log: String, app: String? = nil, folder: AuthFolder) -> Bool {
        guard let o = try? ClaudeSettings(folder: folder).value(), let all = o["hooks"] as? [String: Any] else { return false }
        return hooks.allSatisfy { h in
            let want = group(h, helper: helper, log: log, app: app).foundation
            return (all[h.event] as? [Any])?.contains { ClaudeSettings.same(want, $0) } ?? false
        }
    }

    /// The edits that take out the helper's entries, as the file is now: entries in groups with someone else's first
    /// (their group kept), then groups of its own, each event list and the hooks object pruned when left empty.
    static func removals(_ helper: String, _ o: [String: Any]?) -> [ClaudeSettings.Edit] {
        removals(matching: isOurs(helper), in: o)
    }

    /// The same for any entries `ours` names, in the events listed (nil: every event). The ask entry (WaitingAsk.swift)
    /// takes out its own this way, in PermissionRequest only.
    static func removals(matching ours: @escaping (Any) -> Bool, events only: [String]? = nil,
                         in o: [String: Any]?) -> [ClaudeSettings.Edit] {
        guard let all = o?["hooks"] as? [String: Any] else { return [] }
        let ourGroup = groupOf(ours)
        var mixed: [ClaudeSettings.Edit] = [], whole: [ClaudeSettings.Edit] = []
        for event in all.keys.sorted() where only?.contains(event) ?? true {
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
    /// when they are there already. Refused (`Refusal.claudeTooOld`) for a Claude Code older than `minimumClaude` or of a
    /// version not known (`claudeVersion`: its `--version` answer, from `claudeVersion(claude:folder:base:)`).
    public static func planInstall(helper: String, log: String, app: String? = nil, folder: AuthFolder,
                                   claudeVersion: String?) throws -> ClaudeSettings.Change {
        guard versionOK(claudeVersion) else { throw Refusal.claudeTooOld(found: claudeVersion, minimum: minimumClaude) }
        let s = ClaudeSettings(folder: folder)
        if installed(helper: helper, log: log, app: app, folder: folder) { return try s.plan([]) }
        let adds = hooks.map { ClaudeSettings.Edit.append(["hooks", .key($0.event)], group($0, helper: helper, log: log, app: app)) }
        return try s.plan(removals(helper, try s.value()) + adds)
    }

    /// The change that takes out exactly the helper's entries, planned, nothing written.
    public static func planRemove(helper: String, folder: AuthFolder) throws -> ClaudeSettings.Change {
        let s = ClaudeSettings(folder: folder)
        return try s.plan(removals(helper, try s.value()))
    }

    /// Plans and writes the entries (after a backup of the file as it was, when there was one): the change written. Give
    /// install and remove backups of their own, so a removal never overwrites the copy kept from before the install.
    @discardableResult
    public static func install(helper: String, log: String, app: String? = nil, folder: AuthFolder, backup: URL?,
                               claudeVersion: String?) throws -> ClaudeSettings.Change {
        let c = try planInstall(helper: helper, log: log, app: app, folder: folder, claudeVersion: claudeVersion)
        try ClaudeSettings(folder: folder).apply(c, backup: backup)
        preparePending(log)
        return c
    }

    /// `<log>.pending` made an owner-only folder, or made one again when something else (a file, a link) is there: the
    /// helper marks sessions in it. False when it couldn't be.
    @discardableResult
    public static func preparePending(_ log: String) -> Bool {
        let p = pending(log)
        var st = stat()
        if lstat(p, &st) == 0 {
            if (st.st_mode & S_IFMT) == S_IFDIR { return chmod(p, 0o700) == 0 }
            guard unlink(p) == 0 else { return false }
        }
        return mkdir(p, 0o700) == 0 && chmod(p, 0o700) == 0
    }

    /// Plans and writes the removal: the change written. The log and its `pending` folder are the app's to delete.
    @discardableResult
    public static func remove(helper: String, folder: AuthFolder, backup: URL?) throws -> ClaudeSettings.Change {
        let c = try planRemove(helper: helper, folder: folder)
        try ClaudeSettings(folder: folder).apply(c, backup: backup)
        return c
    }

    // MARK: hooks switched off

    /// Claude Code's settings switch hooks off: `disableAllHooks` in a file, or `allowManagedHooksOnly` in an
    /// administrator's or the remote one (then only an administrator's hooks run).
    public enum HooksOff: Equatable, Sendable { case disabled(path: String), managedOnly(path: String) }

    /// The administrator's settings file on a Mac.
    public static let managedSettings = "/Library/Application Support/ClaudeCode/managed-settings.json"

    /// Where an administrator's settings may be: the file, its drop-in folder (every `*.json` in it) and the profiles a
    /// device manager installs (`com.anthropic.claudecode`, for the Mac and for this user).
    public struct Managed: Equatable, Sendable {
        public var file: String
        public var dropIns: String
        public var plists: [String]

        public init(file: String, dropIns: String, plists: [String]) { self.file = file; self.dropIns = dropIns; self.plists = plists }

        public static var mac: Managed {
            Managed(file: managedSettings, dropIns: "/Library/Application Support/ClaudeCode/managed-settings.d",
                    plists: ["/Library/Managed Preferences/com.anthropic.claudecode.plist",
                             "/Library/Managed Preferences/\(NSUserName())/com.anthropic.claudecode.plist"])
        }
    }

    /// The first place that switches hooks off for the profile, of an administrator's (the file, its drop-ins, a device
    /// manager's profiles), the profile's remote-settings.json and its settings.json; those two keys only are read. nil:
    /// hooks may run.
    public static func hooksOff(folder: AuthFolder, managed: Managed = .mac) -> HooksOff? {
        let own = ClaudeSettings(folder: folder).path
        let dropIns = ((try? FileManager.default.contentsOfDirectory(atPath: managed.dropIns)) ?? [])
            .filter { $0.hasSuffix(".json") }.sorted().map { (managed.dropIns as NSString).appendingPathComponent($0) }
        let places = [managed.file] + dropIns + managed.plists
            + [(folder.path as NSString).appendingPathComponent("remote-settings.json"), own]
        for path in places {
            guard let data = RecordFile.read(path, max: ClaudeSettings.max) else { continue }
            let any = path.hasSuffix(".plist") ? try? PropertyListSerialization.propertyList(from: data, format: nil)
                                               : try? JSONSerialization.jsonObject(with: data)
            guard let o = any as? [String: Any] else { continue }
            func on(_ k: String) -> Bool {
                guard let n = o[k] as? NSNumber else { return false }
                return CFGetTypeID(n) == CFBooleanGetTypeID() && n.boolValue
            }
            if on("disableAllHooks") { return .disabled(path: path) }
            if path != own, on("allowManagedHooksOnly") { return .managedOnly(path: path) }
        }
        return nil
    }
}
