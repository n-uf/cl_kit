// ClaudeAuth · the stored sign-in: where an app reads the folder's sign-in itself, behind one protocol. ClaudeAuth never
// reads a store: an app that reads one passes its own reader (cl_audit), an app that doesn't passes none (cl_quick knows
// the account from a running claude's `initialize` answer and takes the record for a guess).

import Foundation
import ProfileCore

/// Reads the folder's stored sign-in (a token with its expiry and plan, none, refused, or unreadable), never writing it.
/// Blocks (a locked store can keep it waiting): call off the main thread.
public protocol StoredSignInReader {
    func read(_ folder: AuthFolder, user: String) -> Login
}
