// AgentUsageDirect · the app's side of one direct read: the library calls back for the credential and for each request, on the
// thread the read runs on, and must have its answer before the callback returns.
//
// That thread is the read's own queue's (BlockingIO), never one of Swift's. The transport runs as a task on Swift's, so waiting for
// it here can't keep it from running; the wait has an end of its own in case the transport has none.

import AgentUsageExchange
internal import CAgentUsageDirect
import ClaudeAuth
import Foundation
import os

final class Host: Sendable {
    private let credential: @Sendable () -> DirectSignIn
    private let transport: any HTTPTransport
    private struct State { var request: Task<Void, Never>?; var cancelled = false }
    private let state = OSAllocatedUnfairLock(initialState: State())

    init(credential: @escaping @Sendable () -> DirectSignIn, transport: any HTTPTransport) { self.credential = credential; self.transport = transport }

    /// The read's answer isn't wanted any more: the request under way ends, and no other is sent.
    func cancel() { state.withLock { $0.cancelled = true; return $0.request }?.cancel() }

    func read(_ request: DirectReadRequest) throws -> DirectReadResult {
        // (the pointer is good while `self` is, and the library keeps none of this past the call)
        try withExtendedLifetime(self) {
            var host = AuHost()
            host.size = UInt32(MemoryLayout<AuHost>.size)
            host.ctx = Unmanaged.passUnretained(self).toOpaque()
            host.credential = { ctx, sink in ctx.map(Host.from)?.answer(sink) }
            host.http = { ctx, request, sink in
                guard let ctx, let request else { return au_http_fail(sink, 2, "no request") }
                Host.from(ctx).answer(request.pointee, sink)
            }
            return try Wire.ask({ au_claude_read($0, &host) }, request)
        }
    }

    private static func from(_ ctx: UnsafeMutableRawPointer) -> Host { Unmanaged<Host>.fromOpaque(ctx).takeUnretainedValue() }

    private func answer(_ sink: OpaquePointer?) {
        switch credential() {
        case .signedIn(let c):
            c.withAccessToken { au_credential_provide(sink, 0, $0, c.keyHash8, c.expiresAt?.timeIntervalSince1970 ?? .nan, c.plan) }
        case .notFound: au_credential_provide(sink, 1, nil, nil, .nan, nil)
        case .denied: au_credential_provide(sink, 2, nil, nil, .nan, nil)
        case .unreadable: au_credential_provide(sink, 3, nil, nil, .nan, nil)
        }
    }

    private func answer(_ asked: AuHttpRequest, _ sink: OpaquePointer?) {
        guard let request = DirectHTTPRequest(asked) else { return au_http_fail(sink, 2, "not a request to send") }
        switch send(request) {
        case .success(let reply):
            reply.body.prefix(request.maxBody).withUnsafeBytes {
                au_http_respond(sink, Int32(clamping: reply.status), $0.bindMemory(to: UInt8.self).baseAddress, $0.count)
            }
        case .failure(.offline): au_http_fail(sink, 0, nil)
        case .failure(.timedOut): au_http_fail(sink, 1, nil)
        case .failure(.other(let words)): au_http_fail(sink, 2, words)
        }
    }

    private func send(_ request: DirectHTTPRequest) -> Result<DirectHTTPReply, DirectHTTPFailure> {
        let transport = transport, reply = OSAllocatedUnfairLock<Result<DirectHTTPReply, DirectHTTPFailure>?>(initialState: nil)
        let done = DispatchGroup()
        let begun = state.withLock { s -> Bool in
            if s.cancelled { return false }
            done.enter()
            s.request = Task {
                let r: Result<DirectHTTPReply, DirectHTTPFailure>
                do throws(DirectHTTPFailure) { r = .success(try await transport.get(request)) } catch { r = .failure(error) }
                reply.withLock { $0 = r }
                done.leave()
            }
            return true
        }
        guard begun else { return .failure(.other("cancelled")) }
        // (the transport keeps the time limit; this one is for a transport that doesn't)
        let ended = done.wait(timeout: .now() + request.timeout + 2)
        let task = state.withLock { s in defer { s.request = nil }; return s.request }
        guard ended == .success, let r = reply.withLock({ $0 }) else { task?.cancel(); return .failure(.timedOut) }
        return r
    }
}

extension DirectHTTPRequest {
    /// Everything copied: the library's pointers are good for the callback only. nil: not https, or a token that is none.
    fileprivate init?(_ r: AuHttpRequest) {
        guard let text = r.url, let url = URL(string: String(cString: text)), url.scheme?.lowercased() == "https" else { return nil }
        var headers: [Header] = []
        if var p = r.headers {
            while let name = p[0], let value = p[1] { headers.append(Header(name: String(cString: name), value: String(cString: value))); p += 2 }
        }
        var credential: DirectCredential?
        if let bearer = r.bearer {
            guard let c = DirectCredential(String(cString: bearer)) else { return nil }
            credential = c
        }
        self.init(url: url, headers: headers, credential: credential, timeout: r.timeout_secs.isFinite ? min(max(r.timeout_secs, 0), 3600) : 60, maxBody: max(0, r.max_body))
    }
}
