import AgentUsageExchange
import AppLifecycle
import ClaudeAuth
import Foundation
import os
@testable import AgentUsageDirect

let start = Date(timeIntervalSince1970: 1_800_000_000)
/// Not a key of anyone's.
let sample = "sample-access-not-real-0123456789"

/// A folder of the test's own, removed with it.
final class Scratch: Sendable {
    let path: String
    init() throws {
        path = NSTemporaryDirectory() + "direct-" + UUID().uuidString.lowercased()
        try FileManager.default.createDirectory(atPath: path, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
    }
    deinit { try? FileManager.default.removeItem(atPath: path) }
    func text(_ name: String) -> String? { FileManager.default.contents(atPath: path + "/" + name).map { String(decoding: $0, as: UTF8.self) } }
    func put(_ name: String, _ data: Data) { FileManager.default.createFile(atPath: path + "/" + name, contents: data) }
    var names: [String] { ((try? FileManager.default.contentsOfDirectory(atPath: path)) ?? []).sorted() }
    var snapshot: SnapshotFile { SnapshotFile(folder: path, name: "reader") }
}

/// An app's store, in memory: it counts how often it is asked.
final class Store: CredentialSource {
    private let state: OSAllocatedUnfairLock<(signIn: DirectSignIn, reads: Int, onMain: Bool)>
    init(_ signIn: DirectSignIn = .signedIn(DirectCredential(sample, expiresAt: start + 28_800, plan: "max")!)) { state = .init(initialState: (signIn, 0, false)) }
    func credential(for folder: AuthFolder) -> DirectSignIn { state.withLock { $0.reads += 1; $0.onMain = $0.onMain || Thread.isMainThread; return $0.signIn } }
    func set(_ s: DirectSignIn) { state.withLock { $0.signIn = s } }
    var reads: Int { state.withLock { $0.reads } }
    var askedOnMain: Bool { state.withLock { $0.onMain } }
}

/// The provider, played: what it was sent, and what it answers.
final class Provider: HTTPTransport {
    typealias Answer = @Sendable (DirectHTTPRequest) async -> Result<DirectHTTPReply, DirectHTTPFailure>
    private let answer: OSAllocatedUnfairLock<Answer>, sent = OSAllocatedUnfairLock<[DirectHTTPRequest]>(initialState: [])
    init(_ answer: @escaping Answer = Provider.usual) { self.answer = OSAllocatedUnfairLock(initialState: answer) }
    func get(_ request: DirectHTTPRequest) async throws(DirectHTTPFailure) -> DirectHTTPReply {
        sent.withLock { $0.append(request) }
        return try await answer.withLock { $0 }(request).get()
    }
    func set(_ a: @escaping Answer) { answer.withLock { $0 = a } }
    var requests: [DirectHTTPRequest] { sent.withLock { $0 } }

    static let account = "00000000-0000-4000-8000-0000000000aa", organization = "00000000-0000-4000-8000-0000000000bb"
    static let usual: Answer = { r in
        let body = r.url.path.hasSuffix("/usage")
            ? #"{"five_hour":{"utilization":41.5,"resets_at":"2027-01-15T10:00:00Z"},"seven_day":{"utilization":12,"resets_at":"2027-01-20T00:00:00Z"}}"#
            : #"{"account":{"uuid":"\#(account)","email":"ann@example.com","has_claude_max":true},"organization":{"uuid":"\#(organization)","name":"Side Lab","organization_type":"claude_max"}}"#
        return .success(DirectHTTPReply(status: 200, body: Data(body.utf8)))
    }
    static func status(_ code: Int) -> Answer { { _ in .success(DirectHTTPReply(status: code, body: Data("{}".utf8))) } }
}

struct World: Sendable {
    let scratch: Scratch, store = Store(), provider = Provider(), exchange: UsageExchange
    init(gate: LifecycleGate? = nil, readOnly: Bool = false, clock: @escaping @Sendable () -> Date = { start }) throws {
        scratch = try Scratch()
        exchange = UsageExchange(.init(owner: URL(fileURLWithPath: scratch.path + "/own"), home: scratch.path, notificationPrefix: "test.\(UUID().uuidString)", isReadOnly: readOnly, gate: gate, clock: clock))
    }
    func open(saved: Bool = true, timing: ReaderTiming = ReaderTiming(poll: 300, endpointSource: "endpoint")) async throws -> DirectReader {
        try await DirectReader.open(.init(folder: AuthFolder(path: scratch.path + "/.claude-work", isDefault: false, home: scratch.path), timing: timing,
                                          snapshot: saved ? scratch.snapshot : nil, userAgent: "example/1.0"), exchange: exchange, credentials: store, http: provider)
    }
}

func failure<T>(_ body: () async throws -> T) async -> AgentUsageError? {
    do { _ = try await body(); return nil } catch { return error as? AgentUsageError ?? AgentUsageError(.internal, "another error: \(error)") }
}

extension ReaderStep {
    var readsSignIn: Int? { actions.compactMap { if case .readSignIn(let g) = $0 { g } else { nil } }.first }
    var fetches: ReaderRequest? { actions.compactMap { if case .fetchUsage(let r) = $0 { r } else { nil } }.first }
}
