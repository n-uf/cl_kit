// ClaudeAuth · the week reset: Claude's week resets, used through Claude Code itself. An app offers "Use a week reset…"
// where the folder's Claude Code has the resets on (the gate) and the week calls for one (the threshold), and opens
// Terminal running `claude "/limit-reset weekly"` on the folder (the script): Claude Code shows the resets left, asks,
// and uses one. The kit reads, counts and claims nothing itself: no token, no Keychain, no request of its own.
//
// Why `weekly` and not a bare `/limit-reset`: Claude Code 2.1.326 takes the argument only while its reset feature is on
// (`[fable|full|5-hour|weekly]`), and `weekly` goes straight to that reset's own question ("Use a weekly reset?", Yes /
// No); a bare `/limit-reset` lists every reset or, with the older 5-hour one on, can use it without a question. The
// initial prompt of an interactive `claude "…"` is submitted as if typed, so the command runs.
//
// Each app keeps its own words, its menu item and key, how it opens Terminal, and what it does once the end mark appears.

import Foundation
import ProfileCore
import os

public enum WeekReset {
    // MARK: the gate

    /// Claude Code's reset feature, and the older one whose `/limit-reset` uses a 5-hour reset without asking.
    public static let feature = "tengu_cedar_ember", oldFeature = "tengu_nifty_lemur"
    /// How old the features' stamp may be, and how far ahead of the clock (a stamp from the future says nothing).
    public static let maxAge: TimeInterval = 24 * 3600
    public static let maxAhead: TimeInterval = 5 * 60

    /// What a folder's record says about the two features, its named keys only.
    public struct Flags: Equatable, Sendable {
        /// `tengu_cedar_ember` is on: its value an object whose `enabled` is the boolean true.
        public var cedar: Bool
        /// `tengu_nifty_lemur` is on, the same way.
        public var lemur: Bool
        /// The stamp beside the object the features were read from (`…At`), in milliseconds since 1970; nil: none.
        public var stampMs: Double?

        public init(cedar: Bool = false, lemur: Bool = false, stampMs: Double? = nil) {
            self.cedar = cedar; self.lemur = lemur; self.stampMs = stampMs
        }
    }

    /// The features in a record's bytes, as Claude Code's CLI reads them: `cachedGrowthBookFeatures` when it is there (not
    /// null), else `cachedFeatureFlags`, the whole object (never key by key across the two); the stamp is the one beside the
    /// object chosen (`cachedGrowthBookFeaturesAt` / `cachedFeatureFlagsAt`), a number (never a boolean). nil: not a JSON
    /// object.
    public static func flags(inJSON data: Data) -> Flags? {
        guard let top = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else { return nil }
        let (features, stampKey): (Any?, String) = {
            if let g = top["cachedGrowthBookFeatures"], !(g is NSNull) { return (g, "cachedGrowthBookFeaturesAt") }
            return (top["cachedFeatureFlags"], "cachedFeatureFlagsAt")
        }()
        func isOn(_ name: String) -> Bool {
            guard let v = (features as? [String: Any])?[name] as? [String: Any], let on = v["enabled"] as? NSNumber else { return false }
            return CFGetTypeID(on) == CFBooleanGetTypeID() && on.boolValue
        }
        var f = Flags(cedar: isOn(feature), lemur: isOn(oldFeature))
        if let n = top[stampKey] as? NSNumber, CFGetTypeID(n) != CFBooleanGetTypeID(), n.doubleValue.isFinite { f.stampMs = n.doubleValue }
        return f
    }

    /// The features in a record file, read as cl_quick's gate reads it: a link on the way resolved first (a dotfiles set-up
    /// may have one), then opened without blocking and without following a link at its end, a regular file only, at most
    /// `RecordFile.max`. nil: no such file, not a plain file, too large, or not a JSON object.
    public static func flags(record path: String) -> Flags? {
        guard let opened = openRecord(path), let data = readRecord(opened.handle) else { return nil }
        return flags(inJSON: data)
    }

    /// An opened record's own stamp (from fstat on what was opened): its modification time, size and file.
    struct FileStamp: Equatable { var sec: Int, nsec: Int, size: Int64, ino: UInt64 }

    /// The record opened: O_RDONLY | O_NONBLOCK | O_NOFOLLOW on the path with its links resolved, fstat a regular file no
    /// larger than `RecordFile.max`. nil otherwise.
    static func openRecord(_ path: String) -> (handle: FileHandle, stamp: FileStamp)? {
        let real = URL(fileURLWithPath: path).resolvingSymlinksInPath().path
        let fd = open(real, O_RDONLY | O_NONBLOCK | O_NOFOLLOW)
        guard fd >= 0 else { return nil }
        let handle = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        var st = stat()
        guard fstat(fd, &st) == 0, (st.st_mode & S_IFMT) == S_IFREG, st.st_size <= off_t(RecordFile.max) else { return nil }
        return (handle, FileStamp(sec: Int(st.st_mtimespec.tv_sec), nsec: Int(st.st_mtimespec.tv_nsec), size: Int64(st.st_size),
                                  ino: UInt64(st.st_ino)))
    }

    /// What was opened, at most `RecordFile.max` (one that grew past it as it was read: nil).
    static func readRecord(_ handle: FileHandle) -> Data? {
        guard let data = try? handle.read(upToCount: RecordFile.max + 1), data.count <= RecordFile.max else { return nil }
        return data
    }

    /// Offered: `tengu_cedar_ember` on, `tengu_nifty_lemur` not (with it, `/limit-reset` may use a 5-hour reset without
    /// asking), and the stamp under `maxAge` old, at most `maxAhead` in the future, and, when `notBefore` is given (the last
    /// sign-in the app saw land on the folder), newer than it: until Claude Code fetches again, the cache is the account's
    /// from before. The app keeps its last sign-in per folder keyed by `AuthFolder.recordPath` (the record the cache is in;
    /// the default folder's is in the home folder). `now` is the caller's clock.
    public static func on(_ f: Flags, now: Date, notBefore: Date? = nil) -> Bool {
        guard f.cedar, !f.lemur, let ms = f.stampMs else { return false }
        let at = ms / 1000, age = now.timeIntervalSince1970 - at
        if let notBefore, at <= notBefore.timeIntervalSince1970 { return false }
        return age <= maxAge && age >= -maxAhead
    }

    /// The gate for a folder, read now (its record: the folder's .claude.json, the home folder's for the default one).
    public static func offered(_ folder: AuthFolder, now: Date = Date(), notBefore: Date? = nil) -> Bool {
        flags(record: folder.recordPath).map { on($0, now: now, notBefore: notBefore) } ?? false
    }

    /// The gate with the record read again only when it changed (the opened file's own modification time, size and inode,
    /// by fstat): one per app, shared by its menus and keys. It keeps only what it read; the last sign-in is the app's
    /// (`notBefore`, passed in on each look), and the age is judged on each look, never kept.
    public final class Gate: @unchecked Sendable {
        /// `kept` is read and changed with it held only.
        private let lock = OSAllocatedUnfairLock()
        private var kept: [String: (stamp: FileStamp, flags: Flags?)] = [:]

        public init() {}

        /// The folder's flags now: nil when its record says nothing (see `flags(record:)`).
        public func flags(_ folder: AuthFolder) -> Flags? {
            let path = folder.recordPath
            guard let opened = WeekReset.openRecord(path) else {
                lock.lock(); kept[path] = nil; lock.unlock()
                return nil
            }
            lock.lock()
            if let k = kept[path], k.stamp == opened.stamp { lock.unlock(); return k.flags }
            lock.unlock()
            let f = WeekReset.readRecord(opened.handle).flatMap(WeekReset.flags(inJSON:))
            // only a good read is kept: one that failed (or a record caught mid-write) is read again at the next look
            lock.lock(); kept[path] = f.map { (opened.stamp, $0) }; lock.unlock()
            return f
        }

        public func offered(_ folder: AuthFolder, now: Date = Date(), notBefore: Date? = nil) -> Bool {
            flags(folder).map { WeekReset.on($0, now: now, notBefore: notBefore) } ?? false
        }
    }

    // MARK: the threshold

    /// The week's level from which a reset is offered (percent): the one threshold both apps use.
    public static let threshold: Double = 95

    /// The week calls for a reset: the week at `threshold` or more as a person reads it (rounded, so a week that shows as
    /// "95%" is one: 94.5 is, 94.4 isn't), or the week (or a limit not said which, `.any`) holds the account back. Never
    /// for the 5-hour limit alone: a full 5-hour with room in the week is not a week reset's.
    public static func wanted(week: Double?, heldBack: HeldBack?) -> Bool {
        if let w = week, w.isFinite, w.rounded() >= threshold { return true }
        guard let h = heldBack else { return false }
        return h.window == .week || h.window == .any || h.alsoFull == .week
    }

    /// The same from a profile's display value: never without numbers to show, signed out or with a sign-in problem (a
    /// sign-in to fix comes first); else its week as it stands at `now` (a passed reset has no percent) and what holds the
    /// profile back.
    public static func wanted(_ d: ProfileDisplay, now: Date = Date()) -> Bool {
        guard d.sign == .ok, !d.needsLogin, let u = d.usage else { return false }
        return wanted(week: u.current(now: now).weekly, heldBack: d.heldBack)
    }

    // MARK: the command and its script

    /// Claude Code's first prompt: the weekly reset's own question, never a bare `/limit-reset`.
    public static let command = "/limit-reset weekly"
    /// `claude`'s arguments for it (`claude "/limit-reset weekly"`), for an app that starts it its own way.
    public static let arguments = [command]

    /// What the script says when the folder isn't there any more as it runs.
    public static func goneWords(_ shown: String) -> String { "\(shown) isn't there any more; nothing started." }

    /// The Terminal script, line by line: from the home folder, a key or another provider from the login shell's own
    /// settings unset (`AuthFolder.providerVariables`), CLAUDE_CONFIG_DIR set for a folder that isn't the default one
    /// (exported as `folder.path` is, which the Keychain item's name is made from) and the folder checked again as it runs
    /// (there as a plain folder, not a link, spelled with a trailing slash or not), or unset for the default one; then
    /// `claude "/limit-reset weekly"`, then, once Claude Code ends, `endMark` made. The app watches for the mark and reads
    /// the usage; it clears a stale mark before it opens the script and gives up waiting after a while; with the folder gone
    /// no mark is made. Every value is quoted (a path, a title or a mark path holding spaces, quotes or `$(…)` is taken as
    /// it is, never run). `removesItself`: the script deletes its own file first. `title`: a first line the window prints
    /// (the app's words). `shown`: the folder as the words name it (default its path).
    public static func scriptLines(claude: String, folder: AuthFolder, endMark: URL? = nil, removesItself: Bool = false,
                                   title: String? = nil, shown: String? = nil) -> [String] {
        let q = SignInScript.q
        var lines = ["#!/bin/zsh -l"]
        if removesItself { lines.append("rm -f -- \"$0\"") }
        lines.append("cd ~")
        lines.append("unset " + AuthFolder.providerVariables.joined(separator: " "))
        if folder.isDefault {
            lines.append("unset CLAUDE_CONFIG_DIR")
        } else {
            lines.append("export CLAUDE_CONFIG_DIR=\(q(folder.path))")
            // the script runs when Terminal opens it, maybe later: the folder is checked again then, never made; its trailing
            // slashes taken off first (`[ -L "link/" ]` follows the link)
            lines.append("d=\"$CLAUDE_CONFIG_DIR\"; while [ \"$d\" != \"${d%/}\" ] && [ \"$d\" != / ]; do d=\"${d%/}\"; done")
            lines.append("[ -d \"$d\" ] && [ ! -L \"$d\" ] || { print -r -- \(q(goneWords(shown ?? folder.path))); exit 1; }")
        }
        // print -r: zsh's echo would take a backslash in a path for an escape
        if let title { lines.append("print -r -- \(q(title))") }
        lines.append("\(q(claude)) \(q(command))")
        if let endMark { lines.append(": > \(q(endMark.path))") }
        return lines
    }

    /// Writes the script to `url` (SignInScript.write: made new, owner only, never through a link). False when it couldn't.
    public static func writeScript(claude: String, folder: AuthFolder, to url: URL, endMark: URL? = nil, removesItself: Bool = false,
                                   title: String? = nil, shown: String? = nil) -> Bool {
        let lines = scriptLines(claude: claude, folder: folder, endMark: endMark, removesItself: removesItself, title: title, shown: shown)
        return SignInScript.write(Data((lines.joined(separator: "\n") + "\n").utf8), to: url)
    }
}
