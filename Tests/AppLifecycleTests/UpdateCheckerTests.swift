import Foundation
import Testing
import os
@testable import AppLifecycle

@Suite(.timeLimit(.minutes(1))) struct UpdateCheckerSafeNetTests {
    // Foundation's `URLProtocol` is not `Sendable`; all mutable state on `StubProtocol`
    // is guarded by `private static let lock = OSAllocatedUnfairLock(initialState: Registry())`.
    private final class StubProtocol: URLProtocol, @unchecked Sendable {
        struct Plan: Sendable {
            var status: Int
            var body: Data = Data()
            var redirectTo: URL? = nil
            /// Set `true` only for redirects expected to be refused: CFNetwork does not synthesize a response
            /// for a custom `URLProtocol` after `completionHandler(nil)`, while emitting `didReceive`/`didFinishLoading`
            /// after `wasRedirectedTo` on a followed redirect races CFNetwork's async `willPerformHTTPRedirection`
            /// callback and can finish the task with 302 instead of 200.
            var deliverRedirectResponse: Bool = false
        }

        private struct Registry {
            var plans: [URL: Plan] = [:]
            var started: Set<URL> = []
        }

        private static let lock = OSAllocatedUnfairLock(initialState: Registry())

        static func register(_ url: URL, _ plan: Plan) {
            lock.withLock {
                $0.plans[url] = plan
                $0.started.remove(url)
            }
        }

        static func unregister(_ url: URL) {
            lock.withLock {
                $0.plans.removeValue(forKey: url)
                $0.started.remove(url)
            }
        }

        static func started(_ url: URL) -> Bool {
            lock.withLock { $0.started.contains(url) }
        }

        override class func canInit(with request: URLRequest) -> Bool { true }
        override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

        override func startLoading() {
            guard let url = request.url else {
                client?.urlProtocol(self, didFailWithError: URLError(.badURL))
                return
            }
            let plan = Self.lock.withLock { state -> Plan? in
                state.started.insert(url)
                return state.plans[url]
            }
            guard let plan else {
                client?.urlProtocol(self, didFailWithError: URLError(.badURL))
                return
            }
            if let target = plan.redirectTo {
                let redirectResponse = HTTPURLResponse(url: url, statusCode: plan.status, httpVersion: "HTTP/1.1",
                                                       headerFields: ["Location": target.absoluteString])!
                client?.urlProtocol(self, wasRedirectedTo: URLRequest(url: target), redirectResponse: redirectResponse)
                if plan.deliverRedirectResponse {
                    client?.urlProtocol(self, didReceive: redirectResponse, cacheStoragePolicy: .notAllowed)
                    client?.urlProtocolDidFinishLoading(self)
                }
                return
            }
            let headers = ["Content-Type": "application/json", "Content-Length": String(plan.body.count)]
            let response = HTTPURLResponse(url: url, statusCode: plan.status, httpVersion: "HTTP/1.1", headerFields: headers)!
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            if !plan.body.isEmpty { client?.urlProtocol(self, didLoad: plan.body) }
            client?.urlProtocolDidFinishLoading(self)
        }

        override func stopLoading() {}
    }

    private func stubbedConfig() -> URLSessionConfiguration {
        let c = UpdateChecker.sessionConfiguration()
        c.protocolClasses = [StubProtocol.self]
        return c
    }

    @Test func sessionConfigurationUsesPublicClientHardening() {
        let c = UpdateChecker.sessionConfiguration()
        #expect(c.urlCache == nil)
        #expect(c.urlCredentialStorage == nil)
        #expect(c.httpCookieStorage == nil)
        #expect(!c.httpShouldSetCookies)
        #expect(c.httpCookieAcceptPolicy == .never)
        #expect(c.requestCachePolicy == .reloadIgnoringLocalCacheData)
        #expect(c.httpAdditionalHeaders?.isEmpty == true)
        #expect(c.timeoutIntervalForRequest == 15)
        #expect(c.timeoutIntervalForResource == 30)
    }

    @Test func acceptsSameOriginHTTPSRedirects() async {
        let okBody = Data(#"{"tag_name":"v26.12.11","html_url":"https://github.com/example/app/releases/tag/v26.12.11"}"#.utf8)
        let cases: [(String, String)] = [
            ("https://api.example.test/same-origin/\(UUID().uuidString)",
             "https://api.example.test/same-origin-target/\(UUID().uuidString)"),
            ("https://api.example.test/same-origin-port/\(UUID().uuidString)",
             "https://API.example.test:443/same-origin-port-target/\(UUID().uuidString)"),
        ]
        for (fromString, toString) in cases {
            let from = URL(string: fromString)!, to = URL(string: toString)!
            StubProtocol.register(to, .init(status: 200, body: okBody))
            StubProtocol.register(from, .init(status: 302, redirectTo: to))
            defer { StubProtocol.unregister(from); StubProtocol.unregister(to) }

            let answer = await UpdateChecker.fetch(URLRequest(url: from), configuration: stubbedConfig())
            #expect(answer == .release(tag: "v26.12.11", page: "https://github.com/example/app/releases/tag/v26.12.11"), "\(fromString) -> \(toString)")
            #expect(StubProtocol.started(to), "same-origin target must be fetched: \(toString)")
        }
    }

    @Test func refusesCrossOriginHTTPSRedirects() async {
        let okBody = Data(#"{"tag_name":"v26.12.12","html_url":"https://github.com/example/app/releases/tag/v26.12.12"}"#.utf8)
        let cases: [(String, String)] = [
            ("https://api.example.test/cross-host/\(UUID().uuidString)",
             "https://other.example.test/release/\(UUID().uuidString)"),
            ("https://api.example.test/cross-port/\(UUID().uuidString)",
             "https://api.example.test:8443/release/\(UUID().uuidString)"),
            ("https://api.example.test/downgrade/\(UUID().uuidString)",
             "http://api.example.test/release/\(UUID().uuidString)"),
        ]
        for (fromString, toString) in cases {
            let from = URL(string: fromString)!, to = URL(string: toString)!
            StubProtocol.register(to, .init(status: 200, body: okBody))
            StubProtocol.register(from, .init(status: 302, redirectTo: to, deliverRedirectResponse: true))
            defer { StubProtocol.unregister(from); StubProtocol.unregister(to) }

            let answer = await UpdateChecker.fetch(URLRequest(url: from), configuration: stubbedConfig())
            #expect(answer == .notNow, "\(fromString) -> \(toString): got \(answer)")
            #expect(!StubProtocol.started(to), "refused redirect target must never be requested: \(toString)")
        }
    }

    @Test func refusesNonHTTPSRequests() async {
        let okBody = Data(#"{"tag_name":"v26.12.13","html_url":"https://github.com/example/app/releases/tag/v26.12.13"}"#.utf8)
        for address in [
            "http://api.example.test/plain/\(UUID().uuidString)",
            "HTTP://api.example.test:443/plain-upper/\(UUID().uuidString)",
            "ftp://api.example.test/ftp/\(UUID().uuidString)",
        ] {
            let url = URL(string: address)!
            StubProtocol.register(url, .init(status: 200, body: okBody))
            defer { StubProtocol.unregister(url) }

            let answer = await UpdateChecker.fetch(URLRequest(url: url), configuration: stubbedConfig())
            #expect(answer == .offline, "\(address): got \(answer)")
            #expect(!StubProtocol.started(url), "non-HTTPS request must never be sent: \(address)")
        }
    }
}
