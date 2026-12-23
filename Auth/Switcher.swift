// ClaudeAuth · the switcher: where a switch of a profile's account stands, as one value. It opens nothing, reads nothing and
// knows no clock: an app begins a switch, starts a ClaudeSignIn for it, and hands back what that says; this answers what it came
// to and what each profile's row should say.
//
// One rule holds it together: every switch has a ticket (its generation, one more each time anything begins or is
// dropped), and a word that comes with another ticket than the switch under way changes nothing. A sign-in stopped, replaced
// or timed out may still answer later: its answer is for a switch that no longer is.
//
// One switch at a time, as there is one sign-in window per app (ClaudeSignIn): beginning another one ends the earlier as
// `replaced`. How the last one of a profile ended stays until it is dismissed or that profile begins again.

import Foundation
import ProfileCore

public struct AccountSwitcher: Equatable, Sendable {
    /// What a switch is for.
    public struct Goal: Equatable, Sendable {
        public enum Kind: Equatable, Sendable {
            /// Another account, known: the sign-in must end on it.
            case to(SignedInAccount)
            /// The same account signed in again.
            case again(SignedInAccount)
            /// Whoever signs in is the account (Claude Code's page is not filled in).
            case add
        }
        /// The app's id for the profile.
        public var profile: String
        public var kind: Kind
        /// The account the folder was on as it began; nil: nobody, or not known.
        public var from: SignedInAccount?

        public init(profile: String, kind: Kind, from: SignedInAccount? = nil) { self.profile = profile; self.kind = kind; self.from = from }

        /// The account the sign-in should end on (ClaudeSignIn's `wanted`); nil: whoever signs in.
        public var wanted: SignedInAccount? {
            switch kind {
            case .to(let a), .again(let a): return a
            case .add: return nil
            }
        }
    }

    /// Which switch a word is about: the one it was begun with, and no other.
    public struct Ticket: Hashable, Sendable { public let generation: UInt64 }

    /// The switch under way.
    public struct Active: Equatable, Sendable {
        public let goal: Goal
        public let ticket: Ticket
        /// How far its sign-in is; nil: not opened yet (the app is still getting ready).
        public internal(set) var state: ClaudeSignIn.State?
    }

    /// What a switch came to.
    public enum Result: Equatable, Sendable {
        /// The folder is on the account asked for, confirmed.
        case reached(SignedInAccount)
        /// An add: someone else than before is signed in now.
        case added(SignedInAccount)
        /// An add: the account that was there before signed in again (the browser was signed in to it).
        case sameAccount(SignedInAccount)
        case wrongAccount(SignedInAccount)
        /// It ended well, but which account it is was never confirmed; the best guess.
        case unverified(SignedInAccount)
        case declined, timedOut
        /// The app's person stopped it.
        case stopped
        /// Another switch was begun.
        case replaced
        case failed(ClaudeSignIn.Failure)

        /// The folder is on the account that was asked for.
        public var succeeded: Bool {
            switch self {
            case .reached, .added: return true
            default: return false
            }
        }
        /// The folder may be on another account than before: what is shown of it is read again.
        public var mayHaveChanged: Bool {
            switch self {
            case .reached, .added, .wrongAccount, .unverified: return true
            default: return false
            }
        }
    }

    public struct Ended: Equatable, Sendable {
        public let goal: Goal
        public let result: Result
    }

    /// Moves on each time a switch begins, ends or is dropped; never back.
    public private(set) var generation: UInt64 = 0
    public private(set) var active: Active?
    /// How each profile's last switch ended, until dismissed.
    public private(set) var ended: [String: Ended] = [:]

    public init() {}

    /// The switch under way is this profile's.
    public func isSwitching(_ profile: String) -> Bool { active?.goal.profile == profile }

    /// Begins a switch: one still under way ends as `replaced`, and what the profile's last one came to is forgotten. The
    /// ticket goes with every word about this one.
    public mutating func begin(_ goal: Goal) -> Ticket {
        if let a = active { close(a, .replaced) }
        ended[goal.profile] = nil
        generation += 1
        let t = Ticket(generation: generation)
        active = Active(goal: goal, ticket: t)
        return t
    }

    /// The sign-in is this far. False: it is another switch's word, nothing changed.
    @discardableResult
    public mutating func moved(to state: ClaudeSignIn.State, _ ticket: Ticket) -> Bool {
        guard active?.ticket == ticket else { return false }
        // (a window that waits for the browser is never "opening" again)
        if active?.state != .waitingForBrowser { active?.state = state }
        return true
    }

    /// The sign-in ended: what the switch came to, or nil when it is another switch's word (nothing changed).
    @discardableResult
    public mutating func finish(_ outcome: ClaudeSignIn.Outcome, _ ticket: Ticket) -> Result? {
        guard let a = active, a.ticket == ticket else { return nil }
        let r = Self.result(outcome, a.goal)
        close(a, r)
        return r
    }

    /// Stops the switch under way (the person's word; the app stops its sign-in too): nil when there is none of this ticket.
    @discardableResult
    public mutating func stop(_ ticket: Ticket) -> Goal? {
        guard let a = active, a.ticket == ticket else { return nil }
        close(a, .stopped)
        return a.goal
    }

    /// How the profile's last switch ended has been seen.
    public mutating func dismiss(_ profile: String) { ended[profile] = nil }

    /// The profile is gone: nothing of it stays, and a switch of it still under way is dropped.
    public mutating func forget(_ profile: String) {
        if isSwitching(profile) { active = nil; generation += 1 }
        ended[profile] = nil
    }

    private mutating func close(_ a: Active, _ r: Result) {
        active = nil
        generation += 1
        ended[a.goal.profile] = Ended(goal: a.goal, result: r)
    }

    /// What a sign-in's outcome means for the goal.
    static func result(_ outcome: ClaudeSignIn.Outcome, _ goal: Goal) -> Result {
        switch outcome {
        case .signedIn(let a):
            guard case .add = goal.kind else { return .reached(a) }
            switch goal.from?.match(a) {
            case .seat?: return .sameAccount(a)
            // the same account, but which of its seats isn't known: neither "added" nor "the same" can be said
            case .seatNotKnown?: return .unverified(a)
            case .different?, nil: return .added(a)
            }
        case .wrongAccount(let a, _): return .wrongAccount(a)
        case .unverified(let a): return .unverified(a)
        case .declined: return .declined
        case .failed(let f): return .failed(f)
        case .stopped: return .stopped
        case .timedOut: return .timedOut
        }
    }
}
