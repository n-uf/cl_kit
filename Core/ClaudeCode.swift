// ProfileCore · Claude Code's folder and account as plain values, for modules that must not depend on a sign-in.
//
// ClaudeAuth owns the sign-in: it names these two `AuthFolder` and `SignedInAccount` and adds what a sign-in needs (the Keychain
// item's names, the environment of a run, each source an account is read from). AgentUsageExchange takes the same values and
// knows nothing of ClaudeAuth. Nothing here reads a file, runs a program or can hold a token.

import Foundation

/// One Claude Code folder, as `claude` is pointed at it: the default one (~/.claude, run with CLAUDE_CONFIG_DIR unset) or
/// any other (run with CLAUDE_CONFIG_DIR set to `path`).
public struct ClaudeCodeFolder: Equatable, Hashable, Sendable {
    /// The folder's path, expanded (no ~), as CLAUDE_CONFIG_DIR is set to it: the Keychain item's name is made from it.
    public let path: String
    /// Claude Code's default folder: run with CLAUDE_CONFIG_DIR UNSET. Set to ~/.claude, Claude Code takes it for a custom
    /// folder (its record inside the folder, its Keychain item with a hash), which is not the default folder's sign-in.
    public let isDefault: Bool
    /// The home folder the default folder and its record are in (a parameter, so the checks use a throwaway home).
    public let home: String

    /// `isDefault`: the app's own answer where it has one (cl_audit's FolderKey); else the rule below.
    public init(path: String, isDefault: Bool? = nil, home: String = NSHomeDirectory()) {
        self.home = home
        self.path = Self.expand(path, home: home)
        self.isDefault = isDefault ?? Self.isDefault(path, home: home)
    }

    /// The default folder however it is spelled: ~ or the full path, a trailing slash, a link to it, another case (the
    /// disk ignores case). The same rule as cl_audit's FolderKey.canonical.
    public static func isDefault(_ path: String, home: String = NSHomeDirectory()) -> Bool {
        canonical(path, home: home) == canonical(home + "/.claude", home: home)
    }

    /// The one spelling two paths of the same folder are compared by.
    public static func canonical(_ path: String, home: String) -> String {
        var p = URL(fileURLWithPath: expand(path, home: home)).standardizedFileURL.resolvingSymlinksInPath().path
        while p.count > 1 && p.hasSuffix("/") { p.removeLast() }
        return p.lowercased()
    }

    static func expand(_ path: String, home: String) -> String {
        if path == "~" { return home }
        if path.hasPrefix("~/") { return home + path.dropFirst(1) }
        return path
    }

    /// The file where Claude Code records which account the folder is signed in to (oauthAccount): the default folder
    /// keeps it in the home folder (~/.claude.json), any other inside the folder.
    public var recordPath: String { NSString(string: isDefault ? home : path).appendingPathComponent(".claude.json") }
}

/// An account as one source names it. Never a token: ids, address, organisation and plan only.
public struct ClaudeCodeAccount: Equatable, Hashable, Sendable {
    /// Where it was read. `process` and `server` are verified; `record` is guessed.
    public enum Origin: String, Codable, Sendable { case process, server, record }

    public var accountID: String?          // Claude's accountUuid (a running process doesn't say it)
    public var email: String?
    public var organizationID: String?     // organizationUuid
    public var organizationName: String?   // what a running process says of its organisation
    public var plan: String?               // the record's planDisplayName, as it is
    public var origin: Origin

    public init(accountID: String? = nil, email: String? = nil, organizationID: String? = nil, organizationName: String? = nil,
                plan: String? = nil, origin: Origin) {
        func clean(_ s: String?) -> String? {
            s.flatMap { let t = $0.trimmingCharacters(in: .whitespacesAndNewlines); return t.isEmpty ? nil : t }
        }
        self.accountID = clean(accountID); self.email = clean(email); self.organizationID = clean(organizationID)
        self.organizationName = clean(organizationName); self.plan = clean(plan); self.origin = origin
    }

    /// Verified (said by the process or by Anthropic) or guessed (read from a file).
    public var source: AccountIdentity.Source { origin == .record ? .guessed : .verified }

    /// It names someone: an account id or an address (either is enough to be signed in).
    public var names: Bool { accountID != nil || email != nil }

    /// ProfileCore's identity (the organisation by its id and its name), where the one seat comparison lives.
    public var identity: AccountIdentity {
        AccountIdentity(account: accountID, email: email, organization: organizationID, organizationName: organizationName,
                        source: source)
    }
}

/// Who a folder's record names now. ClaudeAuth's `FolderRecordReader` is one; AgentUsageExchange has a plain one of its own for an
/// app without ClaudeAuth.
public protocol ClaudeCodeRecords: Sendable {
    /// nil: it names nobody, isn't there or can't be read.
    func account(of folder: ClaudeCodeFolder) -> ClaudeCodeAccount?
}
