import ClaudeAuth
import Foundation
import Testing
import os
@testable import ClaudeHooks

/// A folder of the test's own, removed with it.
private final class Scratch: Sendable {
    let path: String
    init() throws {
        path = NSTemporaryDirectory() + "hooks-" + UUID().uuidString
        try FileManager.default.createDirectory(atPath: path, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
    }
    deinit { try? FileManager.default.removeItem(atPath: path) }
    func put(_ name: String, _ s: String) {
        let p = path + "/" + name
        try? FileManager.default.createDirectory(atPath: (p as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
        try? Data(s.utf8).write(to: URL(fileURLWithPath: p), options: .atomic)
    }
    func append(_ name: String, _ s: String) {
        let fd = open(path + "/" + name, O_WRONLY | O_CREAT | O_APPEND, 0o600)
        _ = s.withCString { write(fd, $0, strlen($0)) }
        close(fd)
    }
}

/// What a watch told, in order, and a wait for the next of a kind.
private final class Told<T: Sendable>: Sendable {
    private let all = OSAllocatedUnfairLock(initialState: [T]())
    func add(_ t: T) { all.withLock { $0.append(t) } }
    var list: [T] { all.withLock { $0 } }
    func first(within s: Double = 8, where ok: @Sendable (T) -> Bool) async -> T? {
        let end = ContinuousClock.now + .seconds(s)
        while ContinuousClock.now < end { if let t = list.first(where: ok) { return t }; try? await Task.sleep(for: .milliseconds(5)) }
        return nil
    }
}

private func sleeper() throws -> Process {
    let p = Process()
    p.executableURL = URL(fileURLWithPath: "/bin/sleep"); p.arguments = ["60"]
    try p.run()
    return p
}

// (the sweep is an hour away in every test here, so what is told is the kernel's word)
@Suite(.timeLimit(.minutes(2))) struct BoardWatchTests {
    @Test func aRowComesAndGoesAsItHappens() async throws {
        let s = try Scratch(), claude = try sleeper(), pid = claude.processIdentifier, told = Told<Waiting.Board.Update>()
        defer { claude.terminate() }
        let board = Waiting.Board(log: s.path + "/log", folder: AuthFolder(path: s.path + "/claude", isDefault: false))
        let w = Waiting.BoardWatch(board, sweep: 3600) { told.add($0) }
        #expect(await told.first { $0.rows.isEmpty } != nil, "told once at the start")
        func event(_ kind: Waiting.Event.Kind, _ hook: String) { s.append("log", Waiting.Event(time: Date(), hook: hook, kind: kind, session: "one", pid: pid, cwd: "/w/a").line + "\n") }

        event(.wait(.question), "Notification")
        let arrived = await told.first { !$0.arrived.isEmpty }
        #expect(arrived?.rows.map(\.session) == ["one"] && arrived?.rows.first?.reason == .question)

        // its status file says where it runs, then that it is busy again: the row changes, then goes
        s.put("claude/sessions/\(pid).json", #"{"sessionId":"one","status":"waiting","entrypoint":"cli"}"#)
        #expect(await told.first { $0.rows.first?.entrypoint == "cli" } != nil)
        try await Task.sleep(for: .milliseconds(20))
        s.put("claude/sessions/\(pid).json", #"{"sessionId":"one","status":"busy","entrypoint":"cli"}"#)
        #expect(await told.first { _ in told.list.last?.rows.isEmpty == true && told.list.count >= 4 } != nil, "\(told.list)")
        w.stop()
    }

    @Test func aSessionThatDiesTakesItsRowWithIt() async throws {
        let s = try Scratch(), claude = try sleeper(), told = Told<Waiting.Board.Update>()
        s.append("log", Waiting.Event(time: Date(), hook: "Stop", kind: .wait(.finished), session: "one", pid: claude.processIdentifier).line + "\n")
        let w = Waiting.BoardWatch(Waiting.Board(log: s.path + "/log", folder: AuthFolder(path: s.path + "/claude", isDefault: false)), sweep: 3600) { told.add($0) }
        #expect(await told.first { $0.rows.count == 1 } != nil)
        kill(claude.processIdentifier, SIGKILL)
        #expect(await told.first { _ in told.list.last?.rows.isEmpty == true } != nil)
        w.stop()
        let n = told.list.count
        s.append("log", Waiting.Event(time: Date(), hook: "Stop", kind: .wait(.finished), session: "two").line + "\n")
        try await Task.sleep(for: .milliseconds(300))
        #expect(told.list.count == n, "stopped: nothing more")
    }
}

@Suite(.timeLimit(.minutes(2))) struct ListenerTests {
    private func request(_ id: String, helper: pid_t) -> String {
        "a1\t\(id)\t\(Int64(Date().timeIntervalSince1970 * 1000))\t\(helper)\t\(getpid())\t\t120\n"
            + #"{"hook_event_name":"PermissionRequest","session_id":"s-\#(id)","tool_name":"Bash","tool_input":{"command":"ls"}}"#
    }

    @Test func aRequestAnEndMarkAndADeadHelperAreHeardAtOnce() async throws {
        let s = try Scratch(), helpers = try [sleeper(), sleeper()], told = Told<Waiting.Ask.Update>()
        defer { helpers.forEach { $0.terminate() } }
        let l = Waiting.Ask.Listener(folder: s.path + "/ask"), q = DispatchQueue(label: "ask")
        #expect(l.start(every: 3600, queue: q, beatQueue: q) { told.add($0) })
        defer { l.stop() }
        #expect(await told.first { $0.requests.isEmpty } != nil)

        s.put("ask/req/r1", request("r1", helper: helpers[0].processIdentifier))
        #expect(await told.first { $0.requests.map(\.id) == ["r1"] } != nil)
        #expect(l.answer(id: "r1", .allow))
        s.put("ask/end/r1", "answered\n")
        #expect(await told.first { $0.ended == [Waiting.Ask.Ended(id: "r1", end: .answered)] && $0.requests.isEmpty } != nil)

        // killed: it leaves its request and says nothing
        s.put("ask/req/r2", request("r2", helper: helpers[1].processIdentifier))
        #expect(await told.first { $0.requests.map(\.id) == ["r2"] } != nil)
        kill(helpers[1].processIdentifier, SIGKILL)
        #expect(await told.first { $0.ended == [Waiting.Ask.Ended(id: "r2", end: .gone)] } != nil)
        #expect(!FileManager.default.fileExists(atPath: s.path + "/ask/req/r2"))
    }
}
