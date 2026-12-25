// SafeNet · how a request that carries a sign-in is sent. The app makes the request, its headers and what is in them; nothing here
// names, holds or keeps any of that.

import Foundation

public enum AuthenticatedClient {
    /// A reply bigger than this is given up.
    public static let defaultMaxBytes = 1 * 1024 * 1024

    /// Keeps nothing: no cache, no cookies, nothing on the disk.
    public static func configuration(timeoutForRequest: TimeInterval = 20, timeoutForResource: TimeInterval = 30) -> URLSessionConfiguration {
        CappedSession.configuration(timeoutForRequest: timeoutForRequest, timeoutForResource: timeoutForResource)
    }

    /// Only https on the very host and port that were asked: what the request carries never follows a redirect elsewhere.
    public static func shouldFollowRedirect(from original: URL?, to next: URL?) -> Bool {
        RedirectPolicy.sameOrigin.allows(from: original, to: next)
    }

    /// Sends it in a session of its own. Any HTTP status is an answer. Throws a URLError: `.unsupportedURL` when the address isn't https
    /// (nothing is sent), `.dataLengthExceedsMaximum` past `maxBytes`, `.cancelled` as soon as the task is cancelled, or the session's.
    public static func send(_ request: URLRequest, maxBytes: Int = defaultMaxBytes,
                            configuration: URLSessionConfiguration = AuthenticatedClient.configuration()) async throws -> (Data, HTTPURLResponse) {
        try await CappedSession(maxBytes: maxBytes, redirects: .sameOrigin).send(request, configuration: configuration)
    }

    /// The same for a caller that isn't async. `done` is called once, on any thread (on this one, before `send` returns, when nothing is
    /// sent): the body with no error, or an error with no body.
    @preconcurrency
    public static func send(_ request: URLRequest, maxBytes: Int = defaultMaxBytes,
                            configuration: URLSessionConfiguration = AuthenticatedClient.configuration(),
                            done: @escaping @Sendable (Data?, URLResponse?, (any Error)?) -> Void) {
        CappedSession(maxBytes: maxBytes, redirects: .sameOrigin).start(request, configuration: configuration) { done($0, $1, $2) }
    }
}
