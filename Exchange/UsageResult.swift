// AgentUsageExchange · a result: what is known of one seat and product at one time, picked by the library from every program's
// records (contract/v2/result.schema.json, version 1). What the numbers mean (fresh or stale, the level, the pace, which limit
// stops the seat) is worked out in it. An app shows it; it never works any of that out again.

import Foundation
import ProfileCore

public struct UsageResult: Codable, Equatable, Sendable {
    /// What a refresh did. A peek is always `notRequested`.
    public enum Refresh: String, Codable, Sendable {
        case notRequested = "not_requested"
        /// What was there is enough, or another program just asked.
        case reused
        case refreshed
        /// The provider said to wait.
        case deferred
        /// Another program is asking still.
        case inProgress = "in_progress"
        case failed
        case noSource = "no_source"
    }
    public enum Degraded: String, Codable, Sendable {
        case lockUnavailable = "lock_unavailable", storeUnavailable = "store_unavailable", newerFormat = "newer_format", identityChanged = "identity_changed"
    }
    public struct Snapshot: Codable, Equatable, Sendable {
        public var windows: [WindowReading]
        public var credits: [CreditReading]
    }

    public var resultVersion: Int
    /// nil: whose it is wasn't verified. Then it is the caller's own, to be shown for the folder it came from, never shared or compared.
    public var seatKey: SeatKey?
    public var product: Product
    public var asOf: UTCInstant
    /// nil: nothing can be shown. The checks say why.
    public var snapshot: Snapshot?
    /// How the writers of the selected windows and credits knew whose they are: `"bracketed"` or `"claimed"`, as in
    /// `UsageRecord.verifiedIdentity`. The writers' own word, which nothing is selected by. nil: not said; take another word as that.
    public var verifiedIdentity: String?
    /// The latest per source. `nextTryAt` is the deadline in force.
    public var checks: [SourceCheck]
    public var refresh: Refresh
    /// Which of the two main limits stops the seat now; nil: none, as far as is known (which is no permission).
    public var blocker: Blocker?
    public var conflict: UsageConflict?
    /// Only ever false: something here must not drive an automated decision.
    public var automatedActionAllowed: Bool?
    public var pool: UsagePool?
    /// With a refresh: the new evidence was written for others to read.
    public var published: Bool?
    /// With a refresh: why callers couldn't be coordinated, or the evidence not shared.
    public var degraded: Degraded?

    /// One of the plan's limits.
    public func window(_ id: String, scope: String = UsageWindow.everything) -> WindowReading? {
        snapshot?.windows.first { $0.window.id == id && $0.window.scope == scope }
    }
    public func check(_ source: UsageSource) -> SourceCheck? { checks.first { $0.source == source } }

    /// Until when a source isn't to be asked, by the provider's own word to any of this user's programs; nil: it may be.
    public func busyUntil(_ source: UsageSource, now: Date) -> Date? {
        checks.filter { $0.source == source || $0.throttleScope == .quotaDomain }.compactMap { $0.nextTryAt?.date }.filter { $0 > now }.max()
    }
}

public enum UsageFreshness: String, Codable, Sendable { case fresh, stale }

public enum UsageConflict: String, Codable, Sendable {
    /// A later capture shows less use than the provider's own figure for the same period.
    case captureRegression = "capture_regression"
    /// Two equally credible observations of one moment disagree.
    case conflictingValues = "conflicting_values"
}

/// Use against time.
public struct UsagePace: Codable, Equatable, Sendable {
    public enum Verdict: String, Codable, Sendable {
        case ahead, onPace = "on_pace", spare

        /// As a surface's snapshot says it.
        public var surface: SurfaceSnapshot.Pace {
            switch self {
            case .ahead: .ahead
            case .onPace: .onPace
            case .spare: .spare
            }
        }
    }
    /// How much of the period has gone, in percent.
    public var elapsed: Double
    /// nil: nothing to say (no use known, the limit is full, or the period has only begun).
    public var verdict: Verdict?
    public init(elapsed: Double, verdict: Verdict? = nil) { self.elapsed = elapsed; self.verdict = verdict }
}

/// Which limit stops the seat now.
public struct Blocker: Codable, Equatable, Sendable {
    public enum Window: String, Codable, Sendable { case fiveHour = "five_hour", weekly }
    public enum Reason: String, Codable, Sendable {
        case full
        /// The provider refuses its use though the number shows less.
        case refused
    }
    /// Of two, the one that resets last; `also` is the other.
    public var window: Window
    public var reason: Reason
    public var refusal: RefusalReason?
    public var resetsAt: UTCInstant?
    public var also: Window?
    public var freshness: UsageFreshness
}

/// One limit as the library picked it: the observation that won, with its own time, and what it means at `asOf`.
public struct WindowReading: Codable, Equatable, Sendable {
    public var window: UsageWindow
    public var ageSeconds: Int
    public var freshness: UsageFreshness
    public var conflict: UsageConflict?
    /// The end of the period isn't known: shown with its date, never acted on.
    public var displayOnly: Bool
    /// How full it is. `none`: not known, no cap, or stale.
    public var level: Level
    public var pace: UsagePace?

    private enum Key: String, CodingKey { case ageSeconds, freshness, conflict, displayOnly, level, pace }

    public init(from decoder: any Decoder) throws {
        window = try UsageWindow(from: decoder)
        let c = try decoder.container(keyedBy: Key.self)
        ageSeconds = try c.decode(Int.self, forKey: .ageSeconds); freshness = try c.decode(UsageFreshness.self, forKey: .freshness)
        conflict = try c.decodeIfPresent(UsageConflict.self, forKey: .conflict); displayOnly = try c.decodeIfPresent(Bool.self, forKey: .displayOnly) ?? false
        level = try c.decodeIfPresent(Level.self, forKey: .level) ?? .none; pace = try c.decodeIfPresent(UsagePace.self, forKey: .pace)
    }

    public func encode(to encoder: any Encoder) throws {
        try window.encode(to: encoder)
        var c = encoder.container(keyedBy: Key.self)
        try c.encode(ageSeconds, forKey: .ageSeconds); try c.encode(freshness, forKey: .freshness); try c.encodeIfPresent(conflict, forKey: .conflict)
        if displayOnly { try c.encode(true, forKey: .displayOnly) }
        try c.encode(level, forKey: .level); try c.encodeIfPresent(pace, forKey: .pace)
    }
}

public struct CreditReading: Codable, Equatable, Sendable {
    public var credit: UsageCredit
    public var ageSeconds: Int
    public var freshness: UsageFreshness
    public var conflict: UsageConflict?

    private enum Key: String, CodingKey { case ageSeconds, freshness, conflict }

    public init(from decoder: any Decoder) throws {
        credit = try UsageCredit(from: decoder)
        let c = try decoder.container(keyedBy: Key.self)
        ageSeconds = try c.decode(Int.self, forKey: .ageSeconds); freshness = try c.decode(UsageFreshness.self, forKey: .freshness)
        conflict = try c.decodeIfPresent(UsageConflict.self, forKey: .conflict)
    }

    public func encode(to encoder: any Encoder) throws {
        try credit.encode(to: encoder)
        var c = encoder.container(keyedBy: Key.self)
        try c.encode(ageSeconds, forKey: .ageSeconds); try c.encode(freshness, forKey: .freshness); try c.encodeIfPresent(conflict, forKey: .conflict)
    }
}
