// AgentUsageDirect · the credential: the one type in cl_kit that holds a raw OAuth token, and the only file allowed to
// (tools/static-gates.py). It has no text, no JSON and no equality: what it holds is reached by asking for it by name, for as long
// as one closure runs.
//
// The kit reads no store. An app's own CredentialSource does; ClaudeAuth and AgentUsageExchange see `metadata` at most.

import ClaudeAuth
import Foundation

public struct DirectCredential: Sendable, CustomStringConvertible, CustomDebugStringConvertible, CustomReflectable {
    private let accessToken: String
    /// When it runs out; nil: it doesn't say.
    public let expiresAt: Date?
    /// The plan as the sign-in's record names it.
    public let plan: String?

    /// nil: not a token that could go in a header (empty, or with a space, a line end or anything outside ASCII in it).
    public init?(_ accessToken: String, expiresAt: Date? = nil, plan: String? = nil) {
        guard !accessToken.isEmpty, accessToken.utf8.allSatisfy({ (0x21...0x7E).contains($0) }) else { return nil }
        self.accessToken = accessToken; self.plan = plan
        self.expiresAt = expiresAt.flatMap { $0.timeIntervalSince1970.isFinite ? $0 : nil }
    }

    /// The token, for as long as `body` runs: to send it, never to keep, log or show it.
    public func withAccessToken<T, Failure: Error>(_ body: (String) throws(Failure) -> T) throws(Failure) -> T { try body(accessToken) }

    /// Which token it is without the token: the first 8 hex characters of its SHA-256.
    public var keyHash8: String { AuthFolder.sha8(accessToken) }
    /// What the rest of the kit may know of it.
    public var metadata: SignInMetadata? { SignInMetadata(keyHash8: keyHash8, expiresAt: expiresAt, plan: plan) }

    public var description: String { "DirectCredential(\(keyHash8))" }
    public var debugDescription: String { description }
    public var customMirror: Mirror { Mirror(self, children: ["keyHash8": keyHash8]) }
}

/// A folder's stored sign-in, as the app's source read it.
public enum DirectSignIn: Sendable {
    case signedIn(DirectCredential)
    /// None is stored for the folder.
    case notFound
    /// The read was refused, or nobody answered it.
    case denied
    /// Something is stored, but not a sign-in in a known form.
    case unreadable

    /// The same for ClaudeAuth: what is known of the sign-in, without it.
    public var login: Login {
        switch self {
        case .signedIn(let c): c.metadata.map(Login.signedIn) ?? .unreadable
        case .notFound: .notFound
        case .denied: .denied
        case .unreadable: .unreadable
        }
    }
}

/// Where an app gets a folder's credential from: its own reader of its own store. The kit has none.
public protocol CredentialSource: Sendable {
    /// Reads the folder's sign-in, never writing it. It may block (a locked store): it is called on a queue for that, never on the main
    /// thread or on one of Swift's.
    func credential(for folder: AuthFolder) -> DirectSignIn
}

/// The app's source as ClaudeAuth takes one (`AuthTools.stored`): one reader of the store for both.
public struct StoredCredential: StoredSignInReader {
    private let source: any CredentialSource
    public init(_ source: any CredentialSource) { self.source = source }
    public func read(_ folder: AuthFolder, user: String) -> Login { source.credential(for: folder).login }
}
