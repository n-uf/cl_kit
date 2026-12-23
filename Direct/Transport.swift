// AgentUsageDirect · the network, as the app gives it: the kit makes no request of its own. The app sends one with its own stack,
// so the system's proxies and the user's own certificate authorities apply.

import Foundation

/// One GET the library asks for.
public struct DirectHTTPRequest: Sendable {
    /// Always https.
    public let url: URL
    /// None of them is secret.
    public let headers: [Header]
    /// Send it as "Authorization: Bearer …" and nowhere else; nil: none. Not after a redirect to another host.
    public let credential: DirectCredential?
    /// For the whole request.
    public let timeout: TimeInterval
    /// Nothing past this many bytes is read.
    public let maxBody: Int

    public struct Header: Equatable, Sendable {
        public let name: String, value: String
    }
}

public struct DirectHTTPReply: Sendable {
    public var status: Int
    public var body: Data
    public init(status: Int, body: Data) { self.status = status; self.body = body }
}

public enum DirectHTTPFailure: Error, Equatable, Sendable {
    /// No connection: no network, or one that was lost.
    case offline
    case timedOut
    /// A few words saying why: never the URL, a header or the token.
    case other(String)
}

public protocol HTTPTransport: Sendable {
    /// Sends the request once. A reply is any HTTP status. A redirect is followed only to https on the same host; any other is the
    /// reply. When its task is cancelled the answer isn't wanted any more: end the request and throw.
    func get(_ request: DirectHTTPRequest) async throws(DirectHTTPFailure) -> DirectHTTPReply
}
