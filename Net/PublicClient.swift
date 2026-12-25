// SafeNet · how something public is fetched, with nothing in the request that says who asks (an update check).

import Foundation

public enum PublicClient {
    /// A reply bigger than this is given up.
    public static let defaultMaxBytes = 1 * 1024 * 1024

    /// Keeps nothing: no cache, no cookies, nothing on the disk.
    public static func configuration(timeoutForRequest: TimeInterval = 20, timeoutForResource: TimeInterval = 30) -> URLSessionConfiguration {
        CappedSession.configuration(timeoutForRequest: timeoutForRequest, timeoutForResource: timeoutForResource)
    }

    /// Whether `redirects` lets a request to `original` go on to `next`.
    public static func shouldFollowRedirect(from original: URL?, to next: URL?, redirects: RedirectPolicy = .sameOrigin) -> Bool {
        redirects.allows(from: original, to: next)
    }

    /// Sends it in a session of its own. Any HTTP status is an answer. Throws a URLError: `.unsupportedURL` when the address isn't https
    /// (nothing is sent), `.dataLengthExceedsMaximum` past `maxBytes`, `.cancelled` as soon as the task is cancelled, or the session's.
    public static func send(_ request: URLRequest, maxBytes: Int = defaultMaxBytes, redirects: RedirectPolicy = .sameOrigin,
                            configuration: URLSessionConfiguration = PublicClient.configuration()) async throws -> (Data, HTTPURLResponse) {
        try await CappedSession(maxBytes: maxBytes, redirects: redirects).send(request, configuration: configuration)
    }
}
