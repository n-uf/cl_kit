// AgentUsageExchange · what went wrong with a call, as a value. Nothing at this boundary traps: a request that can't be written,
// an answer that can't be read and a refusal of the library's own all come back as one of these.

import AppLifecycle
import Foundation

public struct AgentUsageError: Error, Equatable, Hashable, Sendable, CustomStringConvertible {
    public enum Kind: String, Codable, Sendable {
        /// The library didn't take the request.
        case badInput
        /// The library was built without that provider.
        case unsupported
        /// Something failed inside the library, or on this side of it.
        case `internal`
        /// The library has no such operation, or no way to reach the network (its own words, for a library that has either).
        case unknownOp, noTransport
        /// The answer isn't what the contract says.
        case undecodable
        /// `close()` came first (this one's, or that of the app's gate): nothing was begun.
        case closed
        /// The caller's task was cancelled before the call was made.
        case cancelled
    }

    public var kind: Kind
    /// For a log or a diagnostic, never for a person: no path, address or key is in it.
    public var words: String

    public init(_ kind: Kind, _ words: String) { self.kind = kind; self.words = words }

    public var description: String { "\(kind.rawValue): \(words)" }

    /// Any error on its way out of a call, as one of these.
    package init(_ error: any Error) {
        switch error {
        case let e as AgentUsageError: self = e
        case is LifecycleGate.Closed: self.init(.closed, "closed")
        // (a gate that begins to close cancels what waits in it; a caller's own cancellation is the caller's)
        case is CancellationError: self.init(Task.isCancelled ? .cancelled : .closed, "not begun")
        default: self.init(.internal, String(describing: type(of: error)))
        }
    }
}
