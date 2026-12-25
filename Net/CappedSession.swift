// SafeNet · one request in a session of its own, which keeps nothing and ends with it: no cache, no cookies, a cap on the reply, and
// only the redirects its policy allows. AuthenticatedClient and PublicClient are this with their own rules.

import Foundation
import os

/// Which redirects are followed: https ones only, whatever the case. One that isn't followed ends the request with the redirect's own
/// answer (its 3xx status).
public enum RedirectPolicy: Equatable, Sendable {
    /// None.
    case none
    /// To the host and port that were asked.
    case sameOrigin
    /// To one of these hosts (in any case, on any port). The host that was asked is allowed only when it is named too.
    case allowedHosts(Set<String>)
    /// To any host.
    case httpsOnly

    func allows(from original: URL?, to next: URL?) -> Bool {
        guard let from = Self.secureHost(original), let to = Self.secureHost(next) else { return false }
        switch self {
        case .none: return false
        case .sameOrigin: return to == from && (next?.port ?? 443) == (original?.port ?? 443)
        case .allowedHosts(let hosts): return hosts.contains { $0.lowercased() == to }
        case .httpsOnly: return true
        }
    }

    /// The address's host in lower case; nil when it isn't https or names none.
    static func secureHost(_ url: URL?) -> String? {
        guard let url, url.scheme?.lowercased() == "https", let host = url.host?.lowercased(), !host.isEmpty else { return nil }
        return host
    }
}

final class CappedSession: NSObject, URLSessionDataDelegate {
    typealias Done = @Sendable (Data?, HTTPURLResponse?, (any Error)?) -> Void

    struct State: Sendable {
        var done: Done?
        var session: URLSession?
        var response: HTTPURLResponse?
        var body = Data()
        var ended = false
    }

    let state = OSAllocatedUnfairLock(initialState: State())
    private let maxBytes: Int
    private let redirects: RedirectPolicy

    init(maxBytes: Int, redirects: RedirectPolicy) {
        self.maxBytes = maxBytes
        self.redirects = redirects
    }

    static func configuration(timeoutForRequest: TimeInterval, timeoutForResource: TimeInterval) -> URLSessionConfiguration {
        let c = URLSessionConfiguration.ephemeral
        keepNothing(c)
        c.httpAdditionalHeaders = [:]
        c.timeoutIntervalForRequest = timeoutForRequest
        c.timeoutIntervalForResource = timeoutForResource
        return c
    }

    private static func keepNothing(_ c: URLSessionConfiguration) {
        c.urlCache = nil
        c.urlCredentialStorage = nil
        c.httpCookieStorage = nil
        c.httpShouldSetCookies = false
        c.httpCookieAcceptPolicy = .never
        c.requestCachePolicy = .reloadIgnoringLocalCacheData
    }

    // MARK: sending

    /// Sends it, once. `done` is called exactly once, on any thread: the body and the response, or an error (with the response, if one
    /// had begun) and no body.
    func start(_ request: URLRequest, configuration: URLSessionConfiguration, done: @escaping Done) {
        guard RedirectPolicy.secureHost(request.url) != nil else { return done(nil, nil, URLError(.unsupportedURL)) }
        // (a caller's own configuration keeps nothing either; on a copy, so the caller's object is never changed)
        let own = configuration.copy() as! URLSessionConfiguration
        Self.keepNothing(own)
        let session = URLSession(configuration: own, delegate: self, delegateQueue: nil)
        let task = session.dataTask(with: request)
        let live = state.withLock { s in
            guard !s.ended else { return false }
            s.done = done
            s.session = session
            return true
        }
        guard live else {
            session.invalidateAndCancel()
            return done(nil, nil, URLError(.cancelled))
        }
        task.resume()
    }

    func send(_ request: URLRequest, configuration: URLSessionConfiguration) async throws -> (Data, HTTPURLResponse) {
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                start(request, configuration: configuration) { data, response, error in
                    if let data, let response { continuation.resume(returning: (data, response)) }
                    else { continuation.resume(throwing: error ?? URLError(.badServerResponse)) }
                }
            }
        } onCancel: {
            end(URLError(.cancelled))
        }
    }

    /// The one way a request ends: whoever comes first (its completion, the cap, a cancellation) answers, and later ones find nothing
    /// to answer. An ending before the start leaves its mark, so nothing is sent.
    private func end(_ error: (any Error)?) {
        let last = state.withLock { s in
            let last = s
            s = State(ended: true)
            return last
        }
        let error = error ?? (last.response == nil ? URLError(.badServerResponse) : nil)
        if error == nil { last.session?.finishTasksAndInvalidate() } else { last.session?.invalidateAndCancel() }
        last.done?(error == nil ? last.body : nil, last.response, error)
    }

    // MARK: the session's questions

    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
        completionHandler(redirects.allows(from: task.originalRequest?.url, to: request.url) ? request : nil)
    }

    // (the session has no cache to put it in; said here too)
    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, willCacheResponse proposedResponse: CachedURLResponse,
                    completionHandler: @escaping (CachedURLResponse?) -> Void) {
        completionHandler(nil)
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive response: URLResponse,
                    completionHandler: @escaping (URLSession.ResponseDisposition) -> Void) {
        let fits = response.expectedContentLength <= Int64(maxBytes)
        state.withLock { s in if !s.ended { s.response = response as? HTTPURLResponse } }
        completionHandler(fits ? .allow : .cancel)
        if !fits { end(URLError(.dataLengthExceedsMaximum)) }
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive chunk: Data) {
        let fits = state.withLock { s in
            guard !s.ended else { return true }           // (a chunk already on its way when the request ended)
            guard chunk.count <= maxBytes - s.body.count else { return false }
            s.body.append(chunk)
            return true
        }
        if !fits { end(URLError(.dataLengthExceedsMaximum)) }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: (any Error)?) {
        end(error)
    }

    func urlSession(_ session: URLSession, didBecomeInvalidWithError error: (any Error)?) {
        end(error ?? URLError(.cancelled))
    }
}
