// AgentUsageExchange · whose a measurement is: the one account check every program publishes through.
//
// A running `claude` says its account's address and its organisation's name, no ids; the folder's record has the ids, but may be
// rewritten under it. So a reading belongs to a seat only when three looks agree: the record as the program started, the
// program's own word, and the record after it answered; and when no other folder's account goes by the same two words. The
// library looks at the record once more as the file takes its place. Anything else is published for nobody.
//
// It is the rule of the library's own refresh (agent-usage-model, bracket_verify_claude_among), for an answer the app heard
// itself.

import Foundation
import ProfileCore

/// A folder's account as a program on it began. Made by reading the record, so it can't say what the record didn't.
public struct AccountBracket: Equatable, Sendable {
    public let folder: ClaudeCodeFolder
    /// The account the record named; nil: nobody.
    public let before: ClaudeCodeAccount?

    /// Reads the folder's record now: do it right before the program starts. It is one look at the file's stamp, and a read of it
    /// when it changed since `records` last did.
    public init(opening folder: ClaudeCodeFolder, records: any ClaudeCodeRecords = RecordedAccounts()) {
        self.init(folder: folder, before: records.account(of: folder))
    }
    init(folder: ClaudeCodeFolder, before: ClaudeCodeAccount?) { self.folder = folder; self.before = before }

    /// Why a measurement is nobody's.
    public enum Refusal: String, Error, Equatable, Sendable {
        /// The record or the program doesn't say enough: no record, one without both ids, no word from the program.
        case notKnown
        /// The folder signed in to another account meanwhile, or signed out.
        case switched
        /// The program is on another account than its folder's record.
        case mismatch
        /// Another folder's account goes by the same address and organisation name, so the program's word tells no seat.
        case ambiguous
    }

    struct IDs: Equatable { var account: String, organization: String }

    /// The ids the measurement belongs to. `word`: what the program said of itself; `after`: the record now; `others`: the records
    /// of the other folders on this Mac.
    func verify(word: ClaudeCodeAccount?, after: ClaudeCodeAccount?, others: [ClaudeCodeAccount]) throws(Refusal) -> IDs {
        guard let before, let ids = Self.ids(before) else { throw .notKnown }
        guard let after, Self.ids(after) == ids else { throw .switched }
        guard let word, word.origin == .process, let said = Self.words(word), let own = Self.words(before) else { throw .notKnown }
        guard said == own else { throw .mismatch }
        // (a record that lacks an id isn't known to be the same seat, so it counts as another)
        guard !others.contains(where: { Self.words($0) == own && Self.ids($0) != ids }) else { throw .ambiguous }
        return ids
    }

    /// An id's case counts unless it is a UUID, as in the library's seat keys.
    static func ids(_ a: ClaudeCodeAccount) -> IDs? {
        guard let account = a.accountID, let organization = a.organizationID else { return nil }
        func plain(_ id: String) -> String { UUID(uuidString: id) == nil ? id : id.lowercased() }
        return IDs(account: plain(account), organization: plain(organization))
    }
    /// The address (its case doesn't count) and the organisation's name; nil without both.
    private static func words(_ a: ClaudeCodeAccount) -> [String]? {
        guard let email = a.email, let name = a.organizationName else { return nil }
        return [email.lowercased(), name]
    }
}

/// What shows whose a record is. Only a check that was made gives one: an app can keep it and hand it on, not make it up.
public struct SeatProof: Equatable, Sendable {
    enum Basis: Equatable, Sendable {
        /// The three looks agreed; the folder must still name the seat as the record is written.
        case bracket(ClaudeCodeFolder)
        /// The folder's record alone. Enough to say that asking its source gave nothing, never for numbers.
        case folder(ClaudeCodeFolder)
        /// The provider's own reply named the account.
        case provider
    }
    public let seat: SeatKey
    let basis: Basis

    init(seat: SeatKey, basis: Basis) { self.seat = seat; self.basis = basis }
    /// For AgentUsageDirect: the provider answered with this account's ids.
    package init(provider seat: SeatKey) { self.init(seat: seat, basis: .provider) }

    /// It may stand for a record with numbers in it.
    public var coversNumbers: Bool { if case .folder = basis { false } else { true } }
}

public enum BracketVerdict: Equatable, Sendable {
    case proven(SeatProof)
    /// Show the reading for its folder if you like; it is nobody's to publish.
    case refused(AccountBracket.Refusal)
}
