import Foundation
import Testing
import os
@testable import SafeNet

private func url(_ s: String) -> URL { URL(string: s)! }

/// What both clients promise, asked of each.
enum Client: CaseIterable, Sendable {
    case authenticated, anonymous

    func configuration() -> URLSessionConfiguration {
        StandIn.instead(self == .authenticated ? AuthenticatedClient.configuration() : PublicClient.configuration())
    }

    func send(_ url: URL, maxBytes: Int = 1 << 20) async throws -> (Data, HTTPURLResponse) {
        switch self {
        case .authenticated: try await AuthenticatedClient.send(URLRequest(url: url), maxBytes: maxBytes, configuration: configuration())
        case .anonymous: try await PublicClient.send(URLRequest(url: url), maxBytes: maxBytes, configuration: configuration())
        }
    }
}

@Suite struct BothClientsTests {
    @Test func configurationKeepsNothing() {
        for c in [AuthenticatedClient.configuration(), PublicClient.configuration()] {
            #expect(c.urlCache == nil && c.httpCookieStorage == nil && !c.httpShouldSetCookies && c.httpCookieAcceptPolicy == .never)
            #expect(c.urlCredentialStorage == nil)
            #expect(c.requestCachePolicy == .reloadIgnoringLocalCacheData && c.httpAdditionalHeaders?.isEmpty == true)
            #expect(c.timeoutIntervalForRequest == 20 && c.timeoutIntervalForResource == 30)
        }
        for c in [AuthenticatedClient.configuration(timeoutForRequest: 3, timeoutForResource: 4), PublicClient.configuration(timeoutForRequest: 3, timeoutForResource: 4)] {
            #expect(c.timeoutIntervalForRequest == 3 && c.timeoutIntervalForResource == 4)
        }
        #expect(AuthenticatedClient.defaultMaxBytes == 1 << 20 && PublicClient.defaultMaxBytes == 1 << 20)
    }

    @Test(arguments: Client.allCases) func anyStatusIsAnAnswer(_ client: Client) async {
        for status in [200, 204, 304, 401, 404, 429, 500] {
            let body = Data("{\"s\":\(status)}".utf8), u = StandIn.serve([.reply(status, length: body.count), .body(body), .finish])
            #expect(await end { try await client.send(u) } == .answer(status, body))
        }
        let down = StandIn.serve([.fail(.notConnectedToInternet)])
        #expect(await end { try await client.send(down) } == .error(.notConnectedToInternet))
        let half = StandIn.serve([.reply(200, length: nil), .body(Data("half".utf8)), .fail(.networkConnectionLost)])
        #expect(await end { try await client.send(half) } == .error(.networkConnectionLost))
    }

    /// Only https, and only with a host: anything else is refused before a request is made.
    @Test(arguments: Client.allCases) func sendsOnlyHTTPS(_ client: Client) async {
        for address in ["http://api.example.com", "HTTP://api.example.com:443", "ftp://api.example.com", "ws://api.example.com", "file://", "https://", "//api.example.com", ""] {
            let u = StandIn.serve(address, [.reply(200, length: 0), .finish])
            #expect(await end { try await client.send(u) } == .error(.unsupportedURL), "\(address)")
            #expect(!StandIn.started(u), "\(address) was asked")
        }
    }

    /// Whatever the size, the pieces and the cap: the whole body when it fits, else the one error; what is announced decides alone.
    @Test(arguments: Client.allCases) func theCapHolds(_ client: Client) async {
        var g = Seeded(client == .authenticated ? 1 : 2)
        for round in 0..<60 {
            let cap = Int.random(in: 0...3000, using: &g)
            let size = [cap, cap + 1, max(0, cap - 1), .random(in: 0...6000, using: &g)].randomElement(using: &g)!
            let body = bytes(size, using: &g), announced = Bool.random(using: &g)
            let u = StandIn.serve([.reply(200, length: announced ? size : nil)] + pieces(body, using: &g).map(StandIn.Step.body) + [.finish])
            let expected: End = size <= cap ? .answer(200, body) : .error(.dataLengthExceedsMaximum)
            #expect(await end { try await client.send(u, maxBytes: cap) } == expected, "round \(round): \(size) bytes, cap \(cap), announced \(announced)")
        }
    }

    /// Past the cap the request is given up there and then: these replies never end by themselves.
    @Test(arguments: Client.allCases) func givesUpAtTheCap(_ client: Client) async {
        let announced = StandIn.serve([.reply(200, length: 101)])
        #expect(await end { try await client.send(announced, maxBytes: 100) } == .error(.dataLengthExceedsMaximum))
        #expect(await StandIn.stops(announced))
        let streamed = StandIn.serve([.reply(200, length: nil), .body(Data(count: 60)), .body(Data(count: 60))])
        #expect(await end { try await client.send(streamed, maxBytes: 100) } == .error(.dataLengthExceedsMaximum))
        #expect(await StandIn.stops(streamed))
        // (a reply that says less than it sends)
        let lying = StandIn.serve([.reply(200, length: 10), .body(Data(count: 101))])
        #expect(await end { try await client.send(lying, maxBytes: 100) } == .error(.dataLengthExceedsMaximum))
    }

    @Test(arguments: Client.allCases) func cancellingEndsTheRequest(_ client: Client) async {
        // under way: the reply has begun and never ends
        let open = StandIn.serve([.reply(200, length: nil), .body(Data("a".utf8))])
        let task = Task { await end { try await client.send(open) } }
        #expect(await StandIn.starts(open))
        task.cancel()
        #expect(await task.value == .error(.cancelled))
        #expect(await StandIn.stops(open))
        // before it began: nothing is asked
        let never = StandIn.serve([.reply(200, length: 0), .finish])
        let late = Task { while !Task.isCancelled { await Task.yield() }; return await end { try await client.send(never) } }
        late.cancel()
        #expect(await late.value == .error(.cancelled))
        #expect(!StandIn.started(never))
    }

    /// A cancellation at any moment, against an answer, an overflow or a failure at any moment: one end each. (A continuation resumed
    /// twice stops the program; one never resumed stops the test.)
    @Test(arguments: Client.allCases) func oneEndWhateverTheRace(_ client: Client) async {
        var g = Seeded(client == .authenticated ? 3 : 4)
        await withTaskGroup(of: Void.self) { group in
            for i in 0..<300 {
                let body = Data("ok".utf8), (last, own): ([StandIn.Step], End) = switch i % 3 {
                case 0: ([.body(body), .finish], .answer(200, body))
                case 1: ([.body(Data(count: 65)), .finish], .error(.dataLengthExceedsMaximum))
                default: ([.body(body), .fail(.timedOut)], .error(.timedOut))
                }
                let u = StandIn.serve([.reply(200, length: nil)] + last), pause = UInt64.random(in: 0...2_000_000, using: &g)
                group.addTask {
                    let t = Task { await end { try await client.send(u, maxBytes: 64) } }
                    try? await Task.sleep(nanoseconds: pause)
                    t.cancel()
                    let e = await t.value
                    #expect(e == own || e == .error(.cancelled), "\(e)")
                }
            }
        }
    }
}

@Suite struct AuthenticatedClientTests {
    static let asked = url("https://api.example.com/v1/usage")

    @Test func followsOnlyToTheSameHostAndPort() {
        func follows(_ s: String) -> Bool { AuthenticatedClient.shouldFollowRedirect(from: Self.asked, to: URL(string: s)) }
        for yes in ["https://api.example.com/v2", "HTTPS://API.Example.com/v2", "https://api.example.com:443/v2"] { #expect(follows(yes), "\(yes)") }
        for no in ["https://evil.example/v1/usage", "https://sub.api.example.com/v2", "https://example.com/v2", "https://api.example.com.evil.example/v2",
                   "https://api.example.com@evil.example/v2", "https://api.example.com:8443/v2", "http://api.example.com/v2", "http://api.example.com:443/v2", "/v2", "https:///v2"] {
            #expect(!follows(no), "\(no)")
        }
        #expect(!AuthenticatedClient.shouldFollowRedirect(from: Self.asked, to: nil) && !AuthenticatedClient.shouldFollowRedirect(from: nil, to: Self.asked))
        #expect(!AuthenticatedClient.shouldFollowRedirect(from: url("http://api.example.com/v1"), to: Self.asked))
        #expect(!AuthenticatedClient.shouldFollowRedirect(from: URL(string: "https:///x"), to: URL(string: "https:///x")))
    }

    /// The same through a session: one that isn't followed is the answer, and the other address is never asked.
    @Test func aRedirectElsewhereIsNeverAsked() async {
        let body = Data("there".utf8)
        for (from, to, follows) in [("https://api.example.com", "https://api.example.com", true), ("https://api.example.com", "https://API.example.com:443", true),
                                    ("https://api.example.com:8443", "https://api.example.com:8443", true),
                                    ("https://api.example.com", "https://other.example.com", false), ("https://api.example.com", "https://api.example.com:8443", false),
                                    ("https://api.example.com:8443", "https://api.example.com", false), ("https://api.example.com", "http://api.example.com", false)] {
            let target = StandIn.serve(to, [.reply(200, length: body.count), .body(body), .finish]), first = StandIn.serve(from, [.redirect(target, deliverFallbackResponse: !follows)])
            let e = await end { try await AuthenticatedClient.send(URLRequest(url: first), configuration: Client.authenticated.configuration()) }
            #expect(e == (follows ? .answer(200, body) : .answer(302, Data())), "\(from) to \(to): \(e)")
            #expect(StandIn.started(target) == follows, "\(from) to \(to)")
        }
    }

    /// The form with a closure: called once, a body or an error, never both.
    @Test func theClosureIsCalledOnce() async {
        struct Call: Sendable { var data: Data?, status: Int?, error: URLError.Code? }
        func calls(_ u: URL) async -> [Call] {
            let heard = OSAllocatedUnfairLock(initialState: [Call]())
            AuthenticatedClient.send(URLRequest(url: u), maxBytes: 8, configuration: Client.authenticated.configuration()) { data, response, error in
                heard.withLock { $0.append(Call(data: data, status: (response as? HTTPURLResponse)?.statusCode, error: (error as? URLError)?.code)) }
            }
            _ = await comes { !heard.withLock { $0.isEmpty } }
            _ = StandIn.started(u) ? await StandIn.stops(u) : false
            return heard.withLock { $0 }
        }
        let body = Data("fine".utf8)
        let fine = await calls(StandIn.serve([.reply(200, length: 4), .body(body), .finish]))
        #expect(fine.count == 1 && fine[0].data == body && fine[0].status == 200 && fine[0].error == nil)
        let over = await calls(StandIn.serve([.reply(200, length: nil), .body(Data(count: 9)), .finish]))
        #expect(over.count == 1 && over[0].data == nil && over[0].status == 200 && over[0].error == .dataLengthExceedsMaximum)
        let plain = await calls(StandIn.serve("http://api.example.com", [.reply(200, length: 0), .finish]))
        #expect(plain.count == 1 && plain[0].data == nil && plain[0].status == nil && plain[0].error == .unsupportedURL)
    }
}

@Suite struct PublicClientTests {
    /// Against the rule said another way, over random addresses.
    @Test func eachPolicyFollowsOnlyWhatItSays() {
        var g = Seeded(5)
        let hosts = ["example.com", "www.example.com", "example.org", "example.com.example.org"], ports: [Int?] = [nil, 443, 8443, 80]
        func cased(_ s: String) -> String { String(s.map { Bool.random(using: &g) ? Character($0.uppercased()) : $0 }) }
        for _ in 0..<2000 {
            let scheme = ["https", "https", "https", "http", "ftp"].randomElement(using: &g)!
            let (h1, h2) = (hosts.randomElement(using: &g)!, hosts.randomElement(using: &g)!), (p1, p2) = (ports.randomElement(using: &g)!, ports.randomElement(using: &g)!)
            let allowed = Set(hosts.filter { _ in Bool.random(using: &g) })
            let from = url("https://" + cased(h1) + (p1.map { ":\($0)" } ?? "") + "/a"), to = url(cased(scheme) + "://" + cased(h2) + (p2.map { ":\($0)" } ?? "") + "/b")
            func follows(_ p: RedirectPolicy) -> Bool { PublicClient.shouldFollowRedirect(from: from, to: to, redirects: p) }
            let secure = scheme == "https", same = secure && h1 == h2 && (p1 == p2 || Set([p1, p2]).isSubset(of: [nil, 443]))
            #expect(!follows(.none))
            #expect(follows(.sameOrigin) == same, "\(from) to \(to)")
            #expect(PublicClient.shouldFollowRedirect(from: from, to: to) == same && AuthenticatedClient.shouldFollowRedirect(from: from, to: to) == same)
            #expect(follows(.httpsOnly) == secure, "\(from) to \(to)")
            #expect(follows(.allowedHosts(Set(allowed.map(cased)))) == (secure && allowed.contains(h2)), "\(from) to \(to), \(allowed)")
        }
    }

    @Test func thePolicyHoldsThroughASession() async {
        let body = Data("there".utf8), other = "https://www.example.com", plain = "http://www.example.com", same = "https://api.example.com"
        for (policy, to, follows) in [(RedirectPolicy.sameOrigin, same, true), (.sameOrigin, other, false), (.none, same, false), (.httpsOnly, other, true), (.httpsOnly, plain, false),
                                      (.allowedHosts(["WWW.example.com"]), other, true), (.allowedHosts(["www.example.com"]), same, false), (.allowedHosts(["www.example.com"]), plain, false),
                                      (.allowedHosts([]), same, false)] {
            let target = StandIn.serve(to, [.reply(200, length: body.count), .body(body), .finish]), first = StandIn.serve(same, [.redirect(target, deliverFallbackResponse: !follows)])
            let e = await end { try await PublicClient.send(URLRequest(url: first), redirects: policy, configuration: Client.anonymous.configuration()) }
            #expect(e == (follows ? .answer(200, body) : .answer(302, Data())), "\(policy) to \(to): \(e)")
            #expect(StandIn.started(target) == follows, "\(policy) to \(to)")
        }
    }

    /// The cap is the reply's that comes in the end; a second redirect is held against the address first asked.
    @Test func afterARedirect() async {
        let big = StandIn.serve("https://www.example.com", [.reply(200, length: nil), .body(Data(count: 101))]), first = StandIn.serve([.redirect(big)])
        #expect(await end { try await PublicClient.send(URLRequest(url: first), maxBytes: 100, redirects: .httpsOnly, configuration: Client.anonymous.configuration()) }
                == .error(.dataLengthExceedsMaximum))
        let away = StandIn.serve("https://www.example.com", [.reply(200, length: 0), .finish]), hop = StandIn.serve([.redirect(away, deliverFallbackResponse: true)]), start = StandIn.serve([.redirect(hop)])
        #expect(await end { try await Client.anonymous.send(start) } == .answer(302, Data()))
        #expect(StandIn.started(hop) && !StandIn.started(away))
    }
}

@Suite struct CappedSessionTests {
    private static let reply = HTTPURLResponse(url: url("https://api.example.com/a"), statusCode: 200, httpVersion: nil, headerFields: nil)!

    /// What had come is dropped when the cap is passed, and what still comes isn't kept.
    @Test func dropsTheBodyPastTheCap() {
        let c = CappedSession(maxBytes: 10, redirects: .none), s = URLSession(configuration: PublicClient.configuration()), t = s.dataTask(with: url("https://api.example.com/a"))
        func held() -> Int { c.state.withLock { $0.body.count } }
        c.urlSession(s, dataTask: t, didReceive: Data(count: 6))
        #expect(held() == 6)
        c.urlSession(s, dataTask: t, didReceive: Data(count: 5))
        #expect(held() == 0 && c.state.withLock { $0.ended })
        c.urlSession(s, dataTask: t, didReceive: Data(count: 1))
        #expect(held() == 0)
        s.invalidateAndCancel()
    }

    @Test func neverCachesAReply() {
        let c = CappedSession(maxBytes: 10, redirects: .none), s = URLSession(configuration: PublicClient.configuration()), t = s.dataTask(with: url("https://api.example.com/a"))
        let answers = OSAllocatedUnfairLock(initialState: [Bool]())
        c.urlSession(s, dataTask: t, willCacheResponse: CachedURLResponse(response: Self.reply, data: Data(count: 3))) { r in
            let none = r == nil
            answers.withLock { $0.append(none) }
        }
        #expect(answers.withLock { $0 } == [true])
        s.invalidateAndCancel()
    }

    /// The session's question itself, with no request sent: a redirect that is allowed goes on as the very request proposed, a refused
    /// one as none.
    @Test func answersARedirectWithThatRequestOrNone() {
        let asked = url("https://api.example.com/a"), same = "https://api.example.com/b", other = "https://www.example.com/b", plain = "http://api.example.com/b"
        for (policy, to, follows) in [(RedirectPolicy.none, same, false), (.sameOrigin, same, true), (.sameOrigin, other, false), (.sameOrigin, plain, false),
                                      (.httpsOnly, other, true), (.httpsOnly, plain, false), (.allowedHosts(["www.example.com"]), other, true), (.allowedHosts(["www.example.com"]), same, false)] {
            let c = CappedSession(maxBytes: 10, redirects: policy), s = URLSession(configuration: PublicClient.configuration()), t = s.dataTask(with: asked)
            let response = HTTPURLResponse(url: asked, statusCode: 302, httpVersion: "HTTP/1.1", headerFields: ["Location": to])!
            var next = URLRequest(url: url(to), timeoutInterval: 7)
            next.httpMethod = "POST"; next.httpBody = Data("body".utf8); next.setValue("kept", forHTTPHeaderField: "X-Own")
            let answers = OSAllocatedUnfairLock(initialState: [URLRequest?]())
            c.urlSession(s, task: t, willPerformHTTPRedirection: response, newRequest: next) { r in answers.withLock { $0.append(r) } }
            let given = answers.withLock { $0 }
            #expect(given == [follows ? next : nil], "\(policy) to \(to)")
            if follows, let r = given.first ?? nil {
                #expect(r.url == next.url && r.httpMethod == "POST" && r.httpBody == next.httpBody && r.allHTTPHeaderFields == next.allHTTPHeaderFields && r.timeoutInterval == 7)
            }
            s.invalidateAndCancel()
        }
    }

    /// A configuration made elsewhere keeps nothing either, and is itself left as it was.
    @Test func aCallersConfigurationKeepsNothingEither() async throws {
        let given = StandIn.instead(.ephemeral), cache = URLCache(memoryCapacity: 1 << 20, diskCapacity: 0, directory: nil)
        given.urlCache = cache; given.requestCachePolicy = .returnCacheDataElseLoad; given.httpAdditionalHeaders = ["X-Own": "kept"]
        #expect(given.httpCookieStorage != nil && given.urlCredentialStorage != nil)
        let c = CappedSession(maxBytes: 10, redirects: .none), u = StandIn.serve([.reply(200, length: nil)])
        c.start(URLRequest(url: u), configuration: given) { _, _, _ in }
        let session = try #require(c.state.withLock { $0.session }), used = session.configuration
        #expect(used.urlCache == nil && used.httpCookieStorage == nil && !used.httpShouldSetCookies && used.httpCookieAcceptPolicy == .never)
        #expect(used.requestCachePolicy == .reloadIgnoringLocalCacheData && used.httpAdditionalHeaders?["X-Own"] as? String == "kept")
        #expect(used.urlCredentialStorage == nil && given.urlCredentialStorage != nil)
        #expect(given.urlCache === cache && given.httpCookieStorage != nil && given.requestCachePolicy == .returnCacheDataElseLoad)
        session.invalidateAndCancel()
        #expect(await comes { c.state.withLock { $0.ended } })
    }

    /// A session holds its delegate until it is invalidated: so when the delegate is gone, the session was let go of, however it ended.
    @Test func theSessionEndsWithItsRequest() async {
        weak var gone: CappedSession?
        for steps in [[StandIn.Step.reply(200, length: 0), .finish], [.fail(.timedOut)], [.reply(200, length: 99)], [.reply(200, length: nil), .body(Data(count: 99))]] {
            do {
                let c = CappedSession(maxBytes: 10, redirects: .none)
                gone = c
                _ = await end { try await c.send(URLRequest(url: StandIn.serve(steps)), configuration: Client.anonymous.configuration()) }
            }
            #expect(await comes { gone == nil }, "\(steps)")
        }
    }

    /// An invalidated session answers too.
    @Test func anInvalidSessionIsAnEnd() {
        let c = CappedSession(maxBytes: 10, redirects: .none), s = URLSession(configuration: PublicClient.configuration())
        let errors = OSAllocatedUnfairLock(initialState: [URLError.Code?]())
        c.state.withLock { $0.done = { _, _, error in let code = (error as? URLError)?.code; errors.withLock { $0.append(code) } } }
        c.urlSession(s, didBecomeInvalidWithError: nil)
        c.urlSession(s, didBecomeInvalidWithError: URLError(.timedOut))
        #expect(errors.withLock { $0 } == [.cancelled])
        s.invalidateAndCancel()
    }
}
