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
                    "https://github.com@evil.example/example/app/releases/x", "https://github.com/example/app/releases/../../x/y"] { #expect(Self.repo.page(bad) == Self.repo.page, "\(bad ?? "nil")") }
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

    @Test func neverMakesItsFolderAgain() async {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("updates-" + UUID().uuidString), w = World()
        w.answer(.release(tag: "v26.11.3", page: nil))
        #expect(await w.checker(file: folder.appendingPathComponent("updates.json")).checkIfDue() != nil)
        #expect(!FileManager.default.fileExists(atPath: folder.path))
    }
}

@Suite struct DoctorTests {
    static let redactor = Redactor(home: "/Users/kim.sample", user: "kim.sample", names: ["Acme Payroll"])

    @Test func takesOutWhatNamesAPersonOrOpensADoor() {
        let secrets = ["zed.sample@example.com", "кім@приклад.укр", "00000000-0000-4000-8000-0000000000AB", "sk-ant-oat01-AbC_dEf-123456", "ghp_abcdef123456", "eyJhbGciOi.J9eyJz.dWIi",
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
        for t in ["Claude Code 2.1.326 is too old; 2.1.330 or later is needed.", "settings.json isn't valid JSON", "3 of 6 hooks are there", "macOS 27.0 (26A8425)", "~/.claude-work"] {
            #expect(Self.redactor.redact(t) == t)
        }
        #expect(Self.redactor.redact("/Users/kim.sample/.claude/settings.json") == "~/.claude/settings.json")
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
