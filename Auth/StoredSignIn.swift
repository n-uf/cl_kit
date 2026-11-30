// ClaudeAuth · the stored sign-in: where an app reads the folder's sign-in itself, behind one protocol. ClaudeAuth never
// reads a store: an app that reads one passes its own reader (cl_audit), an app that doesn't passes none (cl_quick knows
// the account from a running claude's `initialize` answer and takes the record for a guess).

import Foundation

/// A stored sign-in as the app's reader read it. The kit only passes it on (`Authenticator.readSignIn`): reading the
/// store's item and parsing its text are the app's own.
public enum Login {
    case token(String, expiresAt: Date?, plan: String?)
    /// No stored sign-in for the folder.
    case notFound
    /// The read was refused or timed out (a locked store, "Don't Allow", a prompt nobody answered).
    case denied
    /// An item is there and was read, but its text isn't a sign-in in a known form. Nothing of its content is kept or
    /// shown: only that it was there.
    case unreadable
}

/// Reads the folder's stored sign-in (a token with its expiry and plan, none, refused, or unreadable), never writing it.
/// Blocks (a locked store can keep it waiting): call off the main thread.
public protocol StoredSignInReader {
    func read(_ folder: AuthFolder, user: String) -> Login
}
