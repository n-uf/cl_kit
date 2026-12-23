import AppLifecycle
import ClaudeAuth
import Foundation
import os
import Testing
@testable import AgentUsageExchange

/// 23 December 2026, 09:03:00 UTC.
let noon = Date(timeIntervalSince1970: 1_798_016_580)

/// A home folder of the test's own with Claude Code folders in it, removed with it.
final class Home: Sendable {
    let path: String
    init() throws {
        path = NSTemporaryDirectory() + "exchange-" + UUID().uuidString.lowercased()
        try FileManager.default.createDirectory(atPath: path, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
    }
    deinit { try? FileManager.default.removeItem(atPath: path) }

    func root(_ name: String) -> URL { URL(fileURLWithPath: path + "/" + name, isDirectory: true) }
    func text(_ name: String) -> String? { FileManager.default.contents(atPath: path + "/" + name).map { String(decoding: $0, as: UTF8.self) } }

    /// The folder ".claude-<name>", signed in to an account; nil: signed out.
    @discardableResult
    func sign(_ name: String, _ person: Person?) throws -> AuthFolder {
        let folder = path + "/.claude-" + name
        try FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true)
        let record = person.map { #"{"oauthAccount":{"accountUuid":"\#($0.account)","emailAddress":"\#($0.email)","organizationUuid":"\#($0.organization)","organizationName":"\#($0.name)"}}"# } ?? "{}"
        try Data(record.utf8).write(to: URL(fileURLWithPath: folder + "/.claude.json"), options: .atomic)
        return AuthFolder(path: folder, isDefault: false, home: path)
    }

    /// Every file below a folder, by its path.
    func files(_ name: String) -> [String] {
        let all = FileManager.default.enumerator(atPath: path + "/" + name)?.allObjects as? [String] ?? []
        var isFolder: ObjCBool = false
        return all.filter { FileManager.default.fileExists(atPath: path + "/" + name + "/" + $0, isDirectory: &isFolder) && !isFolder.boolValue }.sorted()
    }

    /// A stand-in for `claude`: it answers as `person` (after `seconds`), notes that it ran, and may sign the folder in to someone else first.
    func claude(as person: Person, after seconds: Double = 0, switching: Bool = false) throws -> String {
        let file = path + "/claude-" + UUID().uuidString.prefix(8)
        let script = """
        #!/bin/sh
        echo run >> "\(path)/runs"
        while IFS= read -r line; do
          case "$line" in
            *'"initialize"'*) printf '%s\\n' '{"type":"control_response","response":{"subtype":"success","request_id":"ask-1","response":{"account":{"email":"\(person.email)","organization":"\(person.name)"}}}}' ;;
            *'"get_usage"'*)
              sleep \(seconds)
              \(switching ? "cp \"$CLAUDE_CONFIG_DIR/next.json\" \"$CLAUDE_CONFIG_DIR/.claude.json\"" : ":")
              printf '%s\\n' '{"type":"control_response","response":{"subtype":"success","request_id":"ask-2","response":{"rate_limits_available":true,"rate_limits":{"five_hour":{"utilization":33,"resets_at":"2099-01-15T10:00:00Z"},"seven_day":{"utilization":8,"resets_at":"2099-01-20T00:00:00Z"}}}}}' ;;
          esac
        done
        """
        try Data(script.utf8).write(to: URL(fileURLWithPath: file))
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: file)
        return file
    }
    var runs: Int { text("runs")?.split(separator: "\n").count ?? 0 }
}

/// An account of a test's own: no two tests share a seat, so none waits for another's lock.
struct Person: Equatable, Sendable {
    var account = UUID().uuidString.lowercased(), organization = UUID().uuidString.lowercased()
    var email = "ann.\(UInt32.random(in: 0 ... .max))@example.com", name = "Side Lab"

    /// What a running `claude` says of it.
    var word: SignedInAccount { SignedInAccount(email: email, organizationName: name, origin: .process) }
    var record: SignedInAccount { SignedInAccount(accountID: account, email: email, organizationID: organization, organizationName: name, origin: .record) }
    var subject: SeatSubject { .account(vendor: "anthropic", id: account, organization: organization) }
}

func exchange(_ home: Home, _ owner: String = "own", peers: [String] = [], prefix: String = "test.\(UUID().uuidString)", readOnly: Bool = false,
              gate: LifecycleGate? = nil, clock: @escaping @Sendable () -> Date = { noon }) -> UsageExchange {
    UsageExchange(.init(owner: home.root(owner), peers: peers.map(home.root), home: home.path, notificationPrefix: prefix, isReadOnly: readOnly, gate: gate, clock: clock))
}

/// The error a call ends in; nil: it didn't.
func failure<T>(_ body: () async throws -> T) async -> AgentUsageError? {
    do { _ = try await body(); return nil } catch { return error as? AgentUsageError ?? AgentUsageError(.internal, "another error: \(error)") }
}

/// A full five hours, and a week ahead of its time.
let meters = [ClaudeMeter(.fiveHour, usedPercent: 100, resetsAt: noon + 7020), ClaudeMeter(.weekly, usedPercent: 62, resetsAt: noon + 4 * 86_400)]
