// ClaudeAuth · the stored sign-in: what an app's own reader of the folder's sign-in says about it, behind one protocol.
// ClaudeAuth never reads a store: an app that reads one passes its own reader, an app that doesn't passes none (it knows the
// account from a running claude's `initialize` answer and takes the record for a guess).
//
// No key or token passes through here, by construction: what a reader hands over is `SignInMetadata`, whose only trace of
// the key is 8 hex characters of its SHA-256. An app that needs the key itself (to ask Anthropic) keeps it in the module that
// reads it.

import Foundation

/// What is known of a stored sign-in without the sign-in: enough to tell that it changed, when it runs out, and its plan.
public struct SignInMetadata: Equatable, Hashable, Sendable {
    /// The first 8 hex characters of the key's SHA-256 (`AuthFolder.sha8`): two reads with the same one are the same key.
    public let keyHash8: String
    public let expiresAt: Date?
    public let plan: String?

    /// nil: `keyHash8` isn't 8 lowercase hex characters, so a key can't be passed in its place.
    public init?(keyHash8: String, expiresAt: Date?, plan: String?) {
        guard keyHash8.utf8.count == 8, keyHash8.utf8.allSatisfy({ (0x30...0x39).contains($0) || (0x61...0x66).contains($0) }) else { return nil }
        self.keyHash8 = keyHash8; self.expiresAt = expiresAt; self.plan = plan
    }

    /// Whether it had run out at `now` (false when it doesn't say when it does).
    public func expired(at now: Date = Date()) -> Bool { expiresAt.map { $0 <= now } ?? false }
}

/// A stored sign-in as the app's reader read it. The kit only passes it on (`Authenticator.readSignIn`): reading the
/// store's item and parsing its text are the app's own.
public enum Login: Equatable, Sendable {
    /// A sign-in is there, in a known form.
    case signedIn(SignInMetadata)
    /// No stored sign-in for the folder.
    case notFound
    /// The read was refused or timed out (a locked store, "Don't Allow", a prompt nobody answered).
    case denied
    /// An item is there and was read, but its text isn't a sign-in in a known form. Nothing of its content is kept or
    /// shown: only that it was there.
    case unreadable
}

/// Reads the folder's stored sign-in (what is known of it, none, refused, or unreadable), never writing it.
/// Blocks (a locked store can keep it waiting): call off the main thread.
@preconcurrency public protocol StoredSignInReader: Sendable {
    func read(_ folder: AuthFolder, user: String) -> Login
}
