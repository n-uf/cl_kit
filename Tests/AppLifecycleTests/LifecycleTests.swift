import Foundation
import Testing
import os
@testable import AppLifecycle

@Suite(.timeLimit(.minutes(1))) struct TrashWatchTests {
    @Test func asksOnlyAfterTheWholeWait() {
        var w = TrashWatch()
        #expect(w.look(gone: false, uptime: 10) == .idle && !w.isActive)
        #expect(w.look(gone: true, uptime: 100) == .waiting && w.isActive)
        #expect(w.look(gone: true, uptime: 99 + TrashWatch.wait) == .waiting && w.look(gone: true, uptime: 100 + TrashWatch.wait) == .ask)
        // an update: back in time, and the next absence waits anew
        #expect(w.look(gone: false, uptime: 101 + TrashWatch.wait) == .back && w.look(gone: false, uptime: 0) == .idle)
        #expect(w.look(gone: true, uptime: 200 + TrashWatch.wait) == .waiting)
        // a clock behind its start is another boot's
        #expect(w.look(gone: true, uptime: 5) == .waiting && w.look(gone: true, uptime: 4 + TrashWatch.wait) == .waiting)
    }

    /// Whatever the looks: it never asks unless every look for the last 5 seconds found the app away.
    @Test func neverAsksTooSoon() {
        for _ in 0..<500 {
            var w = TrashWatch(), t: UInt64 = 0, away: UInt64?
            for _ in 0..<50 {
                t += .random(in: 0...2_000_000_000)
                let gone = Int.random(in: 0..<6) != 0
                if gone { away = away ?? t } else { away = nil }
                #expect((w.look(gone: gone, uptime: t) == .ask) == (away.map { t - $0 >= TrashWatch.wait } ?? false))
            }
        }
    }

    private final class World: Sendable {
        let state = OSAllocatedUnfairLock(initialState: (gone: true, uptime: UInt64(0), told: [TrashWatcher.Answer]()))
        func set(gone: Bool? = nil, uptime: UInt64? = nil) { state.withLock { if let gone { $0.gone = gone }; if let uptime { $0.uptime = uptime } } }
        func told(_ a: TrashWatcher.Answer) { state.withLock { $0.told.append(a) } }
        var answers: [TrashWatcher.Answer] { state.withLock { $0.told } }
        func watcher() -> TrashWatcher {
            TrashWatcher(queue: DispatchQueue(label: "trash"), every: 0.01, uptime: { self.state.withLock { $0.uptime } }, gone: { self.state.withLock { $0.gone } })
        }
    }

    @Test func theWaitEndsByItself() async throws {
        let world = World()
        /// The wait is over, and `n` answers have come in all (the answer is told right after the wait ends).
        func settle(_ w: TrashWatcher, _ n: Int) async throws {
            let end = ContinuousClock.now + .seconds(5)
            while w.isActive || world.answers.count < n, ContinuousClock.now < end { try await Task.sleep(for: .milliseconds(5)) }
        }
        let w = world.watcher()
        w.begin(world.told); w.begin(world.told)
        try await Task.sleep(for: .milliseconds(100))
        #expect(w.isActive && world.answers.isEmpty)
        world.set(gone: false)
        try await settle(w, 1)
        #expect(world.answers == [.back], "the app came back: told once, and it looks no more")
        // away for good
        world.set(gone: true)
        w.begin(world.told)
        try await Task.sleep(for: .milliseconds(50))
        world.set(uptime: TrashWatch.wait)
        try await settle(w, 2)
        #expect(world.answers == [.back, .ask])
        // there after all: nothing to tell
        world.set(gone: false)
        w.begin(world.told)
        try await settle(w, 2)
        // and cancelled
        world.set(gone: true)
        w.begin(world.told); w.cancel()
        try await Task.sleep(for: .milliseconds(50))
        #expect(world.answers.count == 2 && !w.isActive)
    }

    /// A look still under way when its wait is cancelled and another begun says nothing to the new one: neither that the app is
    /// there, which would end it, nor when it was first seen away.
    @Test func aLookOfACancelledWaitCountsForNothing() {
        for sawGone in [false, true] {
            let looks = OSAllocatedUnfairLock(initialState: 0), told = OSAllocatedUnfairLock(initialState: [String]())
            let looking = DispatchSemaphore(value: 0), go = DispatchSemaphore(value: 0)
            // (the first look is held; the clock it reads after is far behind the later ones')
            let w = TrashWatcher(queue: DispatchQueue(label: "trash"), every: 0.005, uptime: { looks.withLock { $0 } == 1 ? 0 : 2 * TrashWatch.wait }, gone: {
                guard looks.withLock({ $0 += 1; return $0 }) == 1 else { return true }
                looking.signal(); go.wait()
                return sawGone
            })
            w.begin { a in told.withLock { $0.append("first \(a)") } }
            #expect(looking.wait(timeout: .now() + 5) == .success)
            w.cancel()
            w.begin { a in told.withLock { $0.append("second \(a)") } }
            go.signal()
            let end = Date().addingTimeInterval(5)
            while looks.withLock({ $0 }) < 5, w.isActive, Date() < end { usleep(2_000) }
            #expect(w.isActive && told.withLock { $0 }.isEmpty, "\(sawGone): \(told.withLock { $0 })")
            w.cancel()
        }
    }
}

@Suite(.timeLimit(.minutes(1))) struct UpdateCheckerTests {
    typealias Repository = UpdateChecker.Repository
    static let repo = Repository("example/app")!

    @Test func versions() {
        #expect(ReleaseVersion.isNewer("v26.12.1", than: "26.11.30") && ReleaseVersion.isNewer("26.11.10", than: "26.11.9"))
        #expect(!ReleaseVersion.isNewer("26.11.9", than: "26.11.9") && !ReleaseVersion.isNewer("26.11.8", than: "26.11.9"))
        for bad in ["26.11", "26.11.3-beta", "26.11.3.1", "a.b.c", "", "26..3", "26.11.٣", "26.11.1234567"] { #expect(ReleaseVersion.parse(bad) == nil && !ReleaseVersion.isNewer(bad, than: "1.0.0")) }
        #expect(ReleaseVersion.shown("v26.01.3") == "26.1.3")
    }

    @Test func onlyARepositoryGetsIntoTheAddress() {
        #expect(Self.repo.latest.absoluteString == "https://api.github.com/repos/example/app/releases/latest")
        for bad in ["", "a", "a/b/c", "../b", "a/..", "a/b?x", "a/b#c", "a b/c", "a/", "/b", "é/b"] { #expect(Repository(bad) == nil) }
        #expect(Self.repo.page("https://github.com/example/app/releases/tag/v1.0.0").path == "/example/app/releases/tag/v1.0.0")
        for bad in [nil, "http://github.com/example/app/releases/tag/v1", "https://evil.example/example/app/releases/x", "https://github.com/other/app/releases/x",
                    "https://github.com@evil.example/example/app/releases/x", "https://github.com/example/app/releases/../../x/y",
                    "https://github.com/example/app/releases/..", "https://github.com/example/app/releases/tag/..", "https://github.com/example/app/releases/tag/%2e%2e",
                    "https://github.com/example/app/releases/..%2F..%2Fx"] { #expect(Self.repo.page(bad) == Self.repo.page, "\(bad ?? "nil")") }
    }

    @Test func githubsReplies() {
        func a(_ s: Int, _ j: String) -> UpdateChecker.Answer { UpdateChecker.answer(status: s, Data(j.utf8)) }
        #expect(a(200, #"{"tag_name":"v1.2.3","html_url":"u"}"#) == .release(tag: "v1.2.3", page: "u"))
        #expect(a(200, #"{"tag_name":"v1.2.3","draft":true}"#) == .none && a(200, #"{"tag_name":"v1.2.3","prerelease":true}"#) == .none && a(404, "") == .none)
        #expect(a(200, "[]") == .notNow && a(403, "") == .notNow && a(429, "") == .notNow && a(500, "") == .notNow)
    }

    private final class World: Sendable {
        let state = OSAllocatedUnfairLock(initialState: (now: Date(timeIntervalSince1970: 1_800_000_000), on: true, asked: 0, answer: UpdateChecker.Answer.none))
        func pass(_ s: TimeInterval) { state.withLock { $0.now += s } }
        func answer(_ a: UpdateChecker.Answer) { state.withLock { $0.answer = a } }
        func checker(_ version: String = "26.11.1", file: URL?) -> UpdateChecker {
            UpdateChecker(repository: UpdateCheckerTests.repo, current: version, file: file, enabled: { self.state.withLock { $0.on } },
                          ask: { _ in self.state.withLock { $0.asked += 1; return $0.answer } }, now: { self.state.withLock { $0.now } })
        }
        var asked: Int { state.withLock { $0.asked } }
    }

    @Test func asksOnceADayAndOnlyWhenOn() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("updates-" + UUID().uuidString), file = folder.appendingPathComponent("updates.json")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let w = World(), c = w.checker(file: file)
        w.state.withLock { $0.on = false }
        #expect(await c.checkIfDue() == nil && w.asked == 0, "off: no request at all")
        w.state.withLock { $0.on = true }
        w.answer(.release(tag: "v26.11.3", page: "https://github.com/example/app/releases/tag/v26.11.3"))
        #expect(await c.checkIfDue()?.version == "26.11.3" && w.asked == 1)
        #expect(await c.checkIfDue()?.version == "26.11.3" && w.asked == 1)
        // another run of the app: what was seen, and when it asked, are kept
        #expect(await w.checker(file: file).checkIfDue()?.page.lastPathComponent == "v26.11.3" && w.asked == 1)
        #expect(await w.checker("26.11.3", file: file).available == nil, "updated: the notice goes by itself")
        w.pass(86_400); w.answer(.notNow)
        #expect(await c.checkIfDue()?.version == "26.11.3" && w.asked == 2, "what was known stays")
        w.pass(86_400); w.answer(.offline); await c.checkIfDue()
        w.pass(3_599); await c.checkIfDue()
        #expect(w.asked == 3)
        w.pass(1); w.answer(.release(tag: "nonsense", page: nil))
        #expect(await c.checkIfDue() == nil && w.asked == 4, "offline: again in an hour; a tag that is no version is none")
        w.state.withLock { $0.now -= 10 * 86_400 }                                    // the clock was set back: it asks, rather than waiting it out
        await c.checkIfDue()
        #expect(w.asked == 5)
    }

    /// Cancelled while it asks: the answer is dropped, and nothing is written after (the file, removed meanwhile, stays away).
    @Test func aCancelledCheckWritesNothing() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("updates-" + UUID().uuidString), file = folder.appendingPathComponent("updates.json")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let asked = OSAllocatedUnfairLock(initialState: 0)
        for answer in [UpdateChecker.Answer.release(tag: "v26.11.9", page: nil), .offline, .none] {
            let c = UpdateChecker(repository: Self.repo, current: "26.11.1", file: file, enabled: { true }, ask: { _ in
                asked.withLock { $0 += 1 }
                while !Task.isCancelled { try? await Task.sleep(for: .milliseconds(5)) }
                return answer
            })
            let n = asked.withLock { $0 }, check = Task { await c.checkIfDue() }
            while asked.withLock({ $0 }) == n { try await Task.sleep(for: .milliseconds(2)) }
            #expect(FileManager.default.fileExists(atPath: file.path), "that it asked is written down first")
            try FileManager.default.removeItem(at: file)
            check.cancel()
            #expect(await check.value == nil)
            #expect(await c.available == nil && !FileManager.default.fileExists(atPath: file.path), "\(answer)")
        }
        // cancelled before it began: nothing is asked
        let w = World(), c = w.checker(file: file)
        let late = Task { while !Task.isCancelled { await Task.yield() }; return await c.checkIfDue() }
        late.cancel()
        #expect(await late.value == nil && w.asked == 0 && !FileManager.default.fileExists(atPath: file.path))
    }

    @Test func neverMakesItsFolderAgain() async {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("updates-" + UUID().uuidString), w = World()
        w.answer(.release(tag: "v26.11.3", page: nil))
        #expect(await w.checker(file: folder.appendingPathComponent("updates.json")).checkIfDue() != nil)
        #expect(!FileManager.default.fileExists(atPath: folder.path))
    }

    private final class StubProtocol: URLProtocol, @unchecked Sendable {
        // Sendable: all mutable state is guarded by `lock` or `stopped`.
        struct Plan: Sendable {
            var status: Int
            var expectedLength: Int64
            var chunks: [Data]
            var error: (any Error)?
            var redirectTo: URL? = nil
            /// When set, holds after delivering this many chunks until `stopLoading()` or a fallback deadline.
            var holdAfterChunks: Int? = nil
        }

        private struct Registry {
            var plans: [URL: Plan] = [:]
            var deliveredChunks: [URL: Int] = [:]
            var cancelled: Set<URL> = []
        }

        private static let lock = OSAllocatedUnfairLock(initialState: Registry())
        private let stopped = OSAllocatedUnfairLock(initialState: false)
        private let stopSignal = DispatchSemaphore(value: 0)

        static func register(_ url: URL, _ plan: Plan) {
            lock.withLock {
                $0.plans[url] = plan
                $0.deliveredChunks[url] = 0
                $0.cancelled.remove(url)
            }
        }

        static func unregister(_ url: URL) {
            lock.withLock {
                $0.plans.removeValue(forKey: url)
                $0.deliveredChunks.removeValue(forKey: url)
                $0.cancelled.remove(url)
            }
        }

        static func stats(_ url: URL) -> (chunks: Int, cancelled: Bool) {
            lock.withLock { ($0.deliveredChunks[url] ?? 0, $0.cancelled.contains(url)) }
        }

        override class func canInit(with request: URLRequest) -> Bool { true }
        override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

        override func startLoading() {
            guard let url = request.url, let plan = Self.lock.withLock({ $0.plans[url] }) else {
                client?.urlProtocol(self, didFailWithError: URLError(.badURL))
                return
            }
            if let error = plan.error {
                client?.urlProtocol(self, didFailWithError: error)
                return
            }
            if let target = plan.redirectTo {
                let redirectResponse = HTTPURLResponse(url: url, statusCode: plan.status, httpVersion: "HTTP/1.1",
                                                       headerFields: ["Location": target.absoluteString])!
                client?.urlProtocol(self, wasRedirectedTo: URLRequest(url: target), redirectResponse: redirectResponse)
                return
            }
            var headers: [String: String] = ["Content-Type": "application/json"]
            if plan.expectedLength >= 0 { headers["Content-Length"] = String(plan.expectedLength) }
            let response = HTTPURLResponse(url: url, statusCode: plan.status, httpVersion: "HTTP/1.1", headerFields: headers)!
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            // Deliver chunks asynchronously so cancellation from delegate callbacks takes effect cleanly;
            // when `holdAfterChunks` is set, wait for `stopLoading()` (or fallback deadline) before later chunks.
            let chunks = plan.chunks
            let holdAfter = plan.holdAfterChunks
            DispatchQueue.global(qos: .userInitiated).async { [self] in
                for (index, chunk) in chunks.enumerated() {
                    if let holdAfter, index == holdAfter {
                        _ = stopSignal.wait(timeout: .now() + 2)
                    }
                    if stopped.withLock({ $0 }) { return }
                    Self.lock.withLock { $0.deliveredChunks[url, default: 0] += 1 }
                    client?.urlProtocol(self, didLoad: chunk)
                }
                if stopped.withLock({ $0 }) { return }
                client?.urlProtocolDidFinishLoading(self)
            }
        }

        override func stopLoading() {
            stopped.withLock { $0 = true }
            stopSignal.signal()
            if let url = request.url { Self.lock.withLock { _ = $0.cancelled.insert(url) } }
        }
    }

    private func stubbedConfig() -> URLSessionConfiguration {
        let c = UpdateChecker.sessionConfiguration()
        c.protocolClasses = [StubProtocol.self]
        return c
    }

    @Test func responseCapAndEphemeralConfiguration() async {
        #expect(UpdateChecker.responseMaxBytes == 1 << 20)
        let base = UpdateChecker.sessionConfiguration()
        #expect(base.urlCache == nil && base.httpCookieStorage == nil && !base.httpShouldSetCookies && base.urlCredentialStorage == nil)

        func waitForStop(_ url: URL) async -> (chunks: Int, cancelled: Bool) {
            let deadline = ContinuousClock.now + .seconds(2)
            while !StubProtocol.stats(url).cancelled, ContinuousClock.now < deadline {
                try? await Task.sleep(for: .milliseconds(5))
            }
            return StubProtocol.stats(url)
        }

        // 1. expectedContentLength > 1 MiB: cancelled before streaming body, returns .notNow
        let oversizedHeaderURL = URL(string: "https://api.example.test/oversized-header/\(UUID().uuidString)")!
        let chunk64k = Data(repeating: 0x20, count: 64 << 10)
        StubProtocol.register(oversizedHeaderURL, .init(status: 200, expectedLength: Int64(UpdateChecker.responseMaxBytes + 1),
                                                        chunks: Array(repeating: chunk64k, count: 20), error: nil, holdAfterChunks: 0))
        defer { StubProtocol.unregister(oversizedHeaderURL) }
        let headerAnswer = await UpdateChecker.fetch(URLRequest(url: oversizedHeaderURL), configuration: stubbedConfig())
        let headerStats = await waitForStop(oversizedHeaderURL)
        #expect(headerAnswer == .notNow && headerStats.cancelled && headerStats.chunks < 20, "header cap: \(headerAnswer), \(headerStats)")

        // 2. unknown expectedContentLength (-1) streaming past 1 MiB: cancelled mid-stream, returns .notNow
        let oversizedStreamURL = URL(string: "https://api.example.test/oversized-stream/\(UUID().uuidString)")!
        // 40 * 64 KiB = 2.5 MiB; cap is 16 * 64 KiB = 1 MiB, so chunk 17 trips the cap well before chunk 40
        StubProtocol.register(oversizedStreamURL, .init(status: 200, expectedLength: -1,
                                                        chunks: Array(repeating: chunk64k, count: 40), error: nil, holdAfterChunks: 17))
        defer { StubProtocol.unregister(oversizedStreamURL) }
        let streamAnswer = await UpdateChecker.fetch(URLRequest(url: oversizedStreamURL), configuration: stubbedConfig())
        let streamStats = await waitForStop(oversizedStreamURL)
        #expect(streamAnswer == .notNow && streamStats.cancelled && streamStats.chunks < 40, "stream cap: \(streamAnswer), \(streamStats)")

        // 3. valid JSON right at the exact 1 MiB boundary succeeds
        let exactCapURL = URL(string: "https://api.example.test/exact-cap/\(UUID().uuidString)")!
        let prefix = #"{"tag_name":"v26.12.9","html_url":"https://github.com/example/app/releases/tag/v26.12.9","pad":""#
        let suffix = #""}"#
        let padCount = UpdateChecker.responseMaxBytes - prefix.utf8.count - suffix.utf8.count
        let exactBody = Data((prefix + String(repeating: "a", count: padCount) + suffix).utf8)
        #expect(exactBody.count == UpdateChecker.responseMaxBytes)
        StubProtocol.register(exactCapURL, .init(status: 200, expectedLength: Int64(exactBody.count), chunks: [exactBody], error: nil))
        defer { StubProtocol.unregister(exactCapURL) }
        let exactAnswer = await UpdateChecker.fetch(URLRequest(url: exactCapURL), configuration: stubbedConfig())
        #expect(exactAnswer == .release(tag: "v26.12.9", page: "https://github.com/example/app/releases/tag/v26.12.9"))

        // 4. network error returns .offline
        let offlineURL = URL(string: "https://api.example.test/offline/\(UUID().uuidString)")!
        StubProtocol.register(offlineURL, .init(status: 0, expectedLength: -1, chunks: [], error: URLError(.notConnectedToInternet)))
        defer { StubProtocol.unregister(offlineURL) }
        let offlineAnswer = await UpdateChecker.fetch(URLRequest(url: offlineURL), configuration: stubbedConfig())
        #expect(offlineAnswer == .offline)

        // 5. already-cancelled Swift task returns .offline without hanging
        let cancelledURL = URL(string: "https://api.example.test/cancelled/\(UUID().uuidString)")!
        StubProtocol.register(cancelledURL, .init(status: 200, expectedLength: -1, chunks: [exactBody], error: nil))
        defer { StubProtocol.unregister(cancelledURL) }
        let cfg = stubbedConfig()
        let cancelledTask = Task {
            while !Task.isCancelled { await Task.yield() }
            return await UpdateChecker.fetch(URLRequest(url: cancelledURL), configuration: cfg)
        }
        cancelledTask.cancel()
        #expect(await cancelledTask.value == .offline)

        // 6. mid-stream Swift task cancellation stops the underlying request and returns .offline
        let midCancelURL = URL(string: "https://api.example.test/mid-cancel/\(UUID().uuidString)")!
        StubProtocol.register(midCancelURL, .init(status: 200, expectedLength: -1, chunks: [chunk64k, chunk64k], error: nil, holdAfterChunks: 1))
        defer { StubProtocol.unregister(midCancelURL) }
        let midCancelCfg = stubbedConfig()
        let midCancelTask = Task {
            await UpdateChecker.fetch(URLRequest(url: midCancelURL), configuration: midCancelCfg)
        }
        let chunkDeadline = ContinuousClock.now + .seconds(2)
        while StubProtocol.stats(midCancelURL).chunks < 1, ContinuousClock.now < chunkDeadline {
            try? await Task.sleep(for: .milliseconds(5))
        }
        #expect(StubProtocol.stats(midCancelURL).chunks == 1)
        midCancelTask.cancel()
        let midCancelAnswer = await midCancelTask.value
        let midCancelStats = await waitForStop(midCancelURL)
        #expect(midCancelAnswer == .offline && midCancelStats.cancelled && midCancelStats.chunks == 1, "mid-cancel: \(midCancelAnswer), \(midCancelStats)")

        // 7. HTTP redirects follow to the target and still enforce the response byte cap
        let redirectTargetOK = URL(string: "https://api.example.test/redirect-target-ok/\(UUID().uuidString)")!
        let redirectOK = URL(string: "https://api.example.test/redirect-ok/\(UUID().uuidString)")!
        let okJSON = Data(#"{"tag_name":"v26.12.10","html_url":"https://github.com/example/app/releases/tag/v26.12.10"}"#.utf8)
        StubProtocol.register(redirectTargetOK, .init(status: 200, expectedLength: Int64(okJSON.count), chunks: [okJSON], error: nil))
        StubProtocol.register(redirectOK, .init(status: 302, expectedLength: 0, chunks: [], error: nil, redirectTo: redirectTargetOK))
        defer { StubProtocol.unregister(redirectOK); StubProtocol.unregister(redirectTargetOK) }
        let redirectOKAnswer = await UpdateChecker.fetch(URLRequest(url: redirectOK), configuration: stubbedConfig())
        #expect(redirectOKAnswer == .release(tag: "v26.12.10", page: "https://github.com/example/app/releases/tag/v26.12.10"))

        let redirectTargetOver = URL(string: "https://api.example.test/redirect-target-over/\(UUID().uuidString)")!
        let redirectOver = URL(string: "https://api.example.test/redirect-over/\(UUID().uuidString)")!
        StubProtocol.register(redirectTargetOver, .init(status: 200, expectedLength: Int64(UpdateChecker.responseMaxBytes + 1),
                                                        chunks: [chunk64k], error: nil, holdAfterChunks: 0))
        StubProtocol.register(redirectOver, .init(status: 302, expectedLength: 0, chunks: [], error: nil, redirectTo: redirectTargetOver))
        defer { StubProtocol.unregister(redirectOver); StubProtocol.unregister(redirectTargetOver) }
        let redirectOverAnswer = await UpdateChecker.fetch(URLRequest(url: redirectOver), configuration: stubbedConfig())
        let redirectOverStats = await waitForStop(redirectTargetOver)
        #expect(redirectOverAnswer == .notNow && redirectOverStats.cancelled && redirectOverStats.chunks == 0)

        // 8. non-200 HTTP replies map cleanly through fetch (404 -> .none, 403/429/500 -> .notNow)
        for (status, expected) in [(404, UpdateChecker.Answer.none), (403, .notNow), (429, .notNow), (500, .notNow)] {
            let statusURL = URL(string: "https://api.example.test/status-\(status)/\(UUID().uuidString)")!
            let body = Data(#"{"message":"error"}"#.utf8)
            StubProtocol.register(statusURL, .init(status: status, expectedLength: Int64(body.count), chunks: [body], error: nil))
            defer { StubProtocol.unregister(statusURL) }
            let answer = await UpdateChecker.fetch(URLRequest(url: statusURL), configuration: stubbedConfig())
            #expect(answer == expected, "status \(status): \(answer)")
        }
    }
}

@Suite struct DoctorTests {
    static let redactor = Redactor(home: "/Users/kim.sample", user: "kim.sample", names: ["Acme Payroll"])

    @Test func takesOutWhatNamesAPersonOrOpensADoor() {
        let secrets = ["zed.sample@example.com", "кім@приклад.укр", "00000000-0000-4000-8000-0000000000AB",
                       "sk-ant-" + "oat01-AbC_dEf-123456", "ghp_" + "abcdef123456", "eyJhbGciOi" + ".J9eyJz.dWIi",
                       "/Users/kim.sample", "/Users/someone.else", "kim.sample", "Acme Payroll", "a1b2c3d4e5f6a7b8c9d0e1f2a3b4"]
        for s in secrets {
            for t in ["\(s)", "see \(s).", "(\(s))", "path=\(s)/x", "\"\(s)\", then", "x\n\(s)\ny", "<\(s)>"] {
                #expect(!Self.redactor.redact(t).contains(s), "\(s) in \(t): \(Self.redactor.redact(t))")
            }
        }
        for t in ["Authorization: Bearer abc.def.ghi", "access_token=short1", #""refreshToken": "zzz9""#, "password: hunter2"] {
            let r = Self.redactor.redact(t)
            #expect(r.contains("<key>") && !r.contains("abc.def") && !r.contains("short1") && !r.contains("zzz9") && !r.contains("hunter2"), "\(r)")
        }
    }

    @Test func leavesWhatHelps() {
        for t in ["Claude Code 2.1.326 is too old; 2.1.330 or later is needed.", "settings.json isn't valid JSON", "3 of 6 hooks are there", "macOS 27.0 (26A8425)", "~/.claude-work",
                  "word/1", "averyveryverylongwordindeed/1", "AVeryVeryVeryLongWordIndeed/1", "/opt/homebrew/Cellar/node/24.1.0/bin/node", "/Applications/Example.app/Contents/MacOS/Example"] {
            #expect(Self.redactor.redact(t) == t)
        }
        #expect(Self.redactor.redact("/Users/kim.sample/.claude/settings.json") == "~/.claude/settings.json")
    }

    @Test func aKeyByWhateverNameAndForm() {
        for name in ["oauth_token", "anthropic_api_key", "client_secret", "ANTHROPIC_API_KEY", "x-db-password", "clientSecret", "token", "api key", "_key", "кtoken"] {
            for (open, close) in [("=", ""), (": ", ""), (" = ", "."), ("\": \"", "\""), ("=\"", "\",")] {
                let r = Self.redactor.redact("see \(name)\(open)hunter2\(close) then")
                #expect(!r.contains("hunter2") && r.contains(name) && r.hasSuffix(" then"), "\(r)")
            }
        }
        // base64, its slashes wherever they are
        for s in ["q7Rt/Zk2Lm9/Xw4Pb8Nd1/Vf6Hs3Jc5Ty", "/q7RtZk2Lm9Xw4Pb8Nd1Vf6Hs3Jc5T+/", "Ab/Cd/Ef/Gh/Ij/Kl/Mn/Op/Q7r/St=="] {
            let r = Self.redactor.redact("read \(s) there")
            #expect(r.contains("<id>") && !r.contains(s.dropFirst().prefix(8)) && !r.contains(s.suffix(8)), "\(r)")
        }
    }

    /// "eyJ" begins a signed token, and may as well stand after a slash or a plus of base64: the token's rule must not take a part of
    /// that and leave the rest too short for the others.
    @Test func base64ThatLooksLikeASignedTokenInItsMiddle() {
        #expect(Self.redactor.redact("aB1cD2eF3gH4/eyJ5kL6mN7/oP8qR9sT0uV1==") == "<id>")
        let s = "aB1cD2eF3gH4iJ5kL6mN7oP8qR9sT0uV1"
        for at in 0...s.count {
            for start in ["/eyJ", "+eyJ"] {
                let secret = s.prefix(at) + start + s.dropFirst(at) + "==", r = Self.redactor.redact("read \(secret) there")
                #expect(r.contains("<id>") && r.hasPrefix("read ") && r.hasSuffix(" there") && r.count <= "read /<id> there".count, "\(secret): \(r)")
            }
        }
        let around = [("", ""), ("see ", " there"), ("https://example.com/verify/", "/next"), ("?t=", "&x=1"), ("\"", "\",")]
        // the real ones: signed (three parts), encrypted (five), and one without its signature
        for s in ["eyJhbGciOiJub25lIn0" + ".eyJzdWIiOiJhbm4ifQ." + "c2lnbmF0dXJl", "eyJhbGci" + ".eyJz.dWIi",
                  "eyJhbGci" + ".a2V5.aXY.dGV4dA.dGFn", "eyJhbGci" + ".eyJz"] {
            for (before, after) in around { #expect(Self.redactor.redact(before + s + after) == before + "<key>" + after) }
        }
        // one part alone goes too (in a path as base64 would, its neighbours with it)
        for (before, after) in around {
            let r = Self.redactor.redact(before + "eyJzdWIiOiJhbm4ifQ" + after)
            #expect(!r.contains("eyJ") && !r.contains("ifQ") && (r.contains("<key>") || r.contains("<id>")), "\(r)")
        }
    }

    /// The home folder in each way it may be written, the longer first: none leaves a part of another behind.
    @Test func theHomeFolderHoweverItIsWritten() throws {
        for home in ["/tmp/u", "/private/tmp/u", "/tmp/u/"] {
            let r = Redactor(home: home, user: "", names: [])
            #expect(r.redact("/private/tmp/u/x and /tmp/u/y, /private/tmp/u") == "~/x and ~/y, ~", "\(home): \(r.redact("/private/tmp/u/x and /tmp/u/y"))")
        }
        #expect(Redactor(home: "/", user: "").redact("/usr/bin") == "/usr/bin")
    }

    /// Whatever stands around it, however it is made: nothing of a secret is left, the words around it are, and a second pass
    /// changes nothing.
    @Test func leavesNothingOfASecretWhateverIsAroundIt() {
        let letters = Array("abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ"), digits = Array("0123456789")
        func some(_ from: [Character], _ n: ClosedRange<Int>) -> String { String((0..<Int.random(in: n)).map { _ in from.randomElement()! }) }
        func shuffledCase(_ s: String) -> String { String(s.map { Bool.random() ? Character($0.uppercased()) : $0 }) }
        /// (what is put in the text, what may not be left of it)
        let kinds: [(String, () -> (String, [String]))] = [
            ("a named key", {
                let value = some(letters + digits, 8...40)
                let name = ["", "oauth_", "anthropic_api_", "client_", "x-", some(letters, 1...9) + "_"].randomElement()! + ["token", "key", "secret", "password"].randomElement()!
                let (open, close) = [("=", ""), (": ", ""), (" = ", ""), ("\": \"", "\""), ("=\"", "\"")].randomElement()!; return (shuffledCase(name) + open + value + close, [value])
            }),
            ("base64", {
                while true {
                    let s = Data((0..<Int.random(in: 24...64)).map { _ in UInt8.random(in: 0...255) }).base64EncodedString()
                    // (what makes it one: a small and a capital letter, and a digit beside a letter)
                    guard s.contains("/"), s.contains(where: \.isLowercase), s.contains(where: \.isUppercase),
                          s.range(of: "[A-Za-z][0-9]|[0-9][A-Za-z]", options: .regularExpression) != nil else { continue }
                    return (s, [String(s.prefix(10)), String(s.suffix(10))])
                }
            }),
            ("a long id", { let s = some(letters + digits, 24...60) + "1a"; return (s, [String(s.prefix(10)), String(s.suffix(10))]) }),
            ("an address", { let a = some(letters, 3...9), b = some(letters, 3...9); return ("\(a).\(b)@example.com", ["\(a).\(b)", "example.com"]) }),
            ("an account id", { let s = UUID().uuidString; return (s, [s, String(s.suffix(12))]) }),
            ("a home folder", { let n = some(letters, 5...12) + "." + some(letters, 5...12); return ("/Users/\(n)", [n]) }),
            ("the user", { ("/Users/kim.sample", ["kim", "sample"]) }),
            ("a name", { (shuffledCase("Acme Payroll"), ["Acme", "acme", "Payroll", "payroll"]) }),
        ]
        for (kind, make) in kinds {
            for _ in 0..<400 {
                let (secret, parts) = make()
                let text = "before" + [" ", "\n", " (", " \"", " <", ": ", " path="].randomElement()! + secret + [" ", "\n", ") ", "\" ", "> ", ", ", "; "].randomElement()! + "after"
                let r = Self.redactor.redact(text)
                #expect(!parts.contains { r.contains($0) }, "\(kind) in \(text): \(r)")
                #expect(r.hasPrefix("before") && r.hasSuffix("after") && Self.redactor.redact(r) == r, "\(kind) in \(text): \(r)")
            }
        }
    }

    /// What was found goes to JSON or text only through the redactor: an encoder can't be given a report, or a part of one.
    @Test func aReportCannotBeEncodedAsItIs() throws {
        let r = Doctor.Report(app: "App", version: "1", system: "macOS", madeAt: Date(timeIntervalSince1970: 0),
                              sections: [.init("S", [.init("n", .failed, "client_secret=hunter2")])])
        let parts: [Any] = [r, r.sections, r.sections[0], r.sections[0].findings, r.sections[0].findings[0]]
        for p in parts { #expect(!(p is any Encodable), "\(type(of: p))") }
        let json = try #require(try JSONSerialization.jsonObject(with: r.exportJSON(Self.redactor)) as? NSDictionary)
        #expect(json == ["app": "App", "version": "1", "system": "macOS", "madeAt": "1970-01-01T00:00:00Z",
                         "sections": [["title": "S", "findings": [["name": "n", "status": "failed", "detail": "client_secret=<key>"]]]]] as NSDictionary)
    }

    @Test func isRedactedOnlyOnItsWayOut() async throws {
        let r = await Doctor.examine(app: "App", version: "1.2.3", [
            .init("Hooks", "Settings file") { (.ok, "/Users/kim.sample/.claude/settings.json") },
            .init("Sign-in", "Account") { (.warning, "zed.sample@example.com on Acme Payroll") },
            .init("Hooks", "Log") { (.note, "") },
        ])
        #expect(r.sections.map(\.title) == ["Hooks", "Sign-in"] && r.sections[0].findings.count == 2 && r.status == .warning)
        #expect(r.sections[1].findings[0].detail.contains("zed.sample@example.com"), "the app's own screen shows what was found")
        let text = r.export(Self.redactor), json = String(decoding: try r.exportJSON(Self.redactor), as: UTF8.self)
        for out in [text, json] { #expect(!out.contains("kim.sample") && !out.contains("example.com") && !out.contains("Acme") && out.contains("<address>")) }
        #expect(text.contains("  [ok] Settings file: ~/.claude/settings.json\n") && text.contains("  [note] Log\n"))
        #expect(r.redacted(Self.redactor).redacted(Self.redactor) == r.redacted(Self.redactor))
    }
}
