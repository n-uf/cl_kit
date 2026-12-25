// AgentUsageExchange · a record: what one program knows of one seat and product (contract/v2/record.schema.json, version 2). An
// opaque key, shares, amounts, times and where they came from; there is no member an address, a name, a path or a key could go in.
//
// Amounts are ExactDecimal, times UTCInstant: both go out as they came in. What the numbers mean (fresh, full, ahead of time) is
// the library's to say, and is in a result, not here.

import Foundation
import ProfileCore

public struct UsageRecord: Codable, Equatable, Sendable {
    public private(set) var schemaVersion = 2
    /// The version of the program that wrote it ("26.12.1").
    public var producerVersion: String
    public private(set) var vendor: String
    public var product: Product
    public private(set) var seatKey: SeatKey
    /// How the writer knew whose the numbers are, in the contract's words: `"bracketed"` (the account's stable ids were read before
    /// and after the measurement and were the same) or `"claimed"` (it was told, or read them once). One word for every window and
    /// credit: the weakest they came with. nil: not said, and left out of the JSON.
    public var verifiedIdentity: String?
    public var windows: [UsageWindow]
    public var credits: [UsageCredit]
    public var checks: [SourceCheck]
    public var pool: UsagePool?

    public init(seat: SeatKey, product: Product = .claude, producerVersion: String = UsageExchange.libraryVersion, windows: [UsageWindow] = [],
                credits: [UsageCredit] = [], checks: [SourceCheck], pool: UsagePool? = nil, verifiedIdentity: String? = nil) {
        self.producerVersion = producerVersion; vendor = seat.vendor; self.product = product; seatKey = seat
        self.verifiedIdentity = verifiedIdentity; self.windows = windows; self.credits = credits; self.checks = checks; self.pool = pool
    }

    /// It says how much is used, not only that a source was asked.
    var hasNumbers: Bool { !windows.isEmpty || !credits.isEmpty }
}

public enum TimeBasis: String, Codable, Sendable {
    /// The producer dated the measurement; or only its receipt is known.
    case source, capture
}

/// The provider's reason for refusing use. A word this version doesn't know is `other`, as the contract has it.
public enum RefusalReason: String, Codable, Sendable {
    case limitReached = "limit_reached", fiveHourLimit = "five_hour_limit", weeklyLimit = "weekly_limit", outOfCredits = "out_of_credits"
    case spendLimitReached = "spend_limit_reached", planNotEligible = "plan_not_eligible", other

    /// The provider's own word, whatever it is.
    public init(word: String?) { self = word.flatMap(RefusalReason.init(rawValue:)) ?? .other }
    public init(from decoder: any Decoder) throws { self.init(word: try decoder.singleValueContainer().decode(String.self)) }
}

/// How a limit's period goes.
public enum Cadence: Codable, Equatable, Sendable {
    /// Old use leaves the window as time passes; or use only adds up until the reset.
    case rolling(seconds: Int), fixed(seconds: Int)
    case calendarMonth(months: Int, zone: String)
    case steady

    private enum Key: String, CodingKey { case kind, seconds, months, zone }
    private enum Kind: String, Codable { case rolling, fixed, calendarMonth = "calendar_month", steady }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: Key.self)
        switch try c.decode(Kind.self, forKey: .kind) {
        case .rolling: self = .rolling(seconds: try c.decode(Int.self, forKey: .seconds))
        case .fixed: self = .fixed(seconds: try c.decode(Int.self, forKey: .seconds))
        case .calendarMonth: self = .calendarMonth(months: try c.decode(Int.self, forKey: .months), zone: try c.decode(String.self, forKey: .zone))
        case .steady: self = .steady
        }
    }

    public func encode(to encoder: any Encoder) throws {
        var c = encoder.container(keyedBy: Key.self)
        switch self {
        case .rolling(let s): try c.encode(Kind.rolling, forKey: .kind); try c.encode(s, forKey: .seconds)
        case .fixed(let s): try c.encode(Kind.fixed, forKey: .kind); try c.encode(s, forKey: .seconds)
        case let .calendarMonth(m, zone): try c.encode(Kind.calendarMonth, forKey: .kind); try c.encode(m, forKey: .months); try c.encode(zone, forKey: .zone)
        case .steady: try c.encode(Kind.steady, forKey: .kind)
        }
    }
}

/// One limit as one source saw it.
public struct UsageWindow: Codable, Equatable, Sendable {
    public enum State: String, Codable, Sendable {
        case active
        /// Nothing used since the last reset, so no period runs.
        case idle
        /// The source says the plan has no such limit.
        case inapplicable
    }
    /// The contract tells "there is no reset" (null) from "none was said" (absent).
    public enum Reset: Equatable, Sendable { case notSaid, none, at(UTCInstant) }

    /// The plan's two main limits, by `id`; both have the scope "all".
    public static let fiveHour = "five_hour", weekly = "weekly"
    public static let everything = "all"

    public var id: String
    /// "all", or "model:sonnet-4-5" for a limit of one model.
    public var scope: String
    public var cadence: Cadence
    public var state: State
    /// "percent", "money", "tokens", …
    public var unit: String
    public var currency: String?
    public var used: ExactDecimal?, limit: ExactDecimal?, remaining: ExactDecimal?
    public var unlimited: Bool?
    public var refusal: RefusalReason?
    public var reset: Reset
    public var periodId: String?
    public var observedAt: UTCInstant
    public var timeBasis: TimeBasis
    public var source: UsageSource

    public init(id: String, scope: String = UsageWindow.everything, cadence: Cadence, state: State = .active, unit: String = "percent", currency: String? = nil,
                used: ExactDecimal? = nil, limit: ExactDecimal? = nil, remaining: ExactDecimal? = nil, unlimited: Bool? = nil,
                refusal: RefusalReason? = nil, reset: Reset = .notSaid, periodId: String? = nil, observedAt: UTCInstant, timeBasis: TimeBasis, source: UsageSource) {
        self.id = id; self.scope = scope; self.cadence = cadence; self.state = state; self.unit = unit; self.currency = currency
        self.used = used; self.limit = limit; self.remaining = remaining; self.unlimited = unlimited; self.refusal = refusal
        self.reset = reset; self.periodId = periodId; self.observedAt = observedAt; self.timeBasis = timeBasis; self.source = source
    }

    /// When it resets, where that is known.
    public var resetsAt: UTCInstant? { if case .at(let i) = reset { i } else { nil } }
    /// The share used in percent, for drawing; nil for another unit, or when it wasn't said.
    public var usedPercent: Double? { unit == "percent" ? used?.approximate : nil }

    private enum Key: String, CodingKey {
        case id, scope, cadence, state, unit, currency, used, limit, remaining, unlimited, refusal, resetsAt, periodId, observedAt, timeBasis, source
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: Key.self)
        id = try c.decode(String.self, forKey: .id); scope = try c.decode(String.self, forKey: .scope)
        cadence = try c.decode(Cadence.self, forKey: .cadence); state = try c.decode(State.self, forKey: .state)
        unit = try c.decode(String.self, forKey: .unit); currency = try c.decodeIfPresent(String.self, forKey: .currency)
        used = try c.decodeIfPresent(ExactDecimal.self, forKey: .used); limit = try c.decodeIfPresent(ExactDecimal.self, forKey: .limit)
        remaining = try c.decodeIfPresent(ExactDecimal.self, forKey: .remaining); unlimited = try c.decodeIfPresent(Bool.self, forKey: .unlimited)
        refusal = try c.decodeIfPresent(RefusalReason.self, forKey: .refusal); periodId = try c.decodeIfPresent(String.self, forKey: .periodId)
        reset = !c.contains(.resetsAt) ? .notSaid : try c.decodeIfPresent(UTCInstant.self, forKey: .resetsAt).map(Reset.at) ?? Reset.none
        observedAt = try c.decode(UTCInstant.self, forKey: .observedAt); timeBasis = try c.decode(TimeBasis.self, forKey: .timeBasis)
        source = try c.decode(UsageSource.self, forKey: .source)
    }

    public func encode(to encoder: any Encoder) throws {
        var c = encoder.container(keyedBy: Key.self)
        try c.encode(id, forKey: .id); try c.encode(scope, forKey: .scope); try c.encode(cadence, forKey: .cadence); try c.encode(state, forKey: .state)
        try c.encode(unit, forKey: .unit); try c.encodeIfPresent(currency, forKey: .currency)
        try c.encodeIfPresent(used, forKey: .used); try c.encodeIfPresent(limit, forKey: .limit); try c.encodeIfPresent(remaining, forKey: .remaining)
        try c.encodeIfPresent(unlimited, forKey: .unlimited); try c.encodeIfPresent(refusal, forKey: .refusal)
        switch reset {
        case .notSaid: break
        case .none: try c.encodeNil(forKey: .resetsAt)
        case .at(let i): try c.encode(i, forKey: .resetsAt)
        }
        try c.encodeIfPresent(periodId, forKey: .periodId); try c.encode(observedAt, forKey: .observedAt)
        try c.encode(timeBasis, forKey: .timeBasis); try c.encode(source, forKey: .source)
    }
}

/// One balance. Neither flag says that anything was charged.
public struct UsageCredit: Codable, Equatable, Sendable {
    public var id: String
    public var scope: String
    public var unit: String
    public var currency: String?
    public var used: ExactDecimal?, limit: ExactDecimal?, remaining: ExactDecimal?
    public var unlimited: Bool?, enabled: Bool?, exhausted: Bool?
    public var expiresAt: UTCInstant?
    public var observedAt: UTCInstant
    public var timeBasis: TimeBasis
    public var source: UsageSource

    public init(id: String, scope: String = UsageWindow.everything, unit: String = "money", currency: String? = nil, used: ExactDecimal? = nil,
                limit: ExactDecimal? = nil, remaining: ExactDecimal? = nil, unlimited: Bool? = nil, enabled: Bool? = nil, exhausted: Bool? = nil,
                expiresAt: UTCInstant? = nil, observedAt: UTCInstant, timeBasis: TimeBasis, source: UsageSource) {
        self.id = id; self.scope = scope; self.unit = unit; self.currency = currency; self.used = used; self.limit = limit; self.remaining = remaining
        self.unlimited = unlimited; self.enabled = enabled; self.exhausted = exhausted; self.expiresAt = expiresAt
        self.observedAt = observedAt; self.timeBasis = timeBasis; self.source = source
    }
}

/// The latest result of asking one source.
public struct SourceCheck: Codable, Equatable, Sendable {
    public enum Outcome: String, Codable, Sendable {
        case ok, empty, noPlan = "no_plan", noSignIn = "no_sign_in", accessDenied = "access_denied", invalidResponse = "invalid_response", offline, busy
        case unsupported, unavailable, inProgress = "in_progress"
    }
    public enum ThrottleScope: String, Codable, Sendable { case source, quotaDomain = "quota_domain" }

    public var source: UsageSource
    public var outcome: Outcome
    public var checkedAt: UTCInstant
    /// Where it failed ("timeout", "exit").
    public var failureStage: String?
    /// The provider's own busy deadline, never an app's schedule.
    public var nextTryAt: UTCInstant?
    /// Whose deadline that is; nil: the source's.
    public var throttleScope: ThrottleScope?

    public init(source: UsageSource, outcome: Outcome, checkedAt: UTCInstant, failureStage: String? = nil, nextTryAt: UTCInstant? = nil,
                throttleScope: ThrottleScope? = nil) {
        self.source = source; self.outcome = outcome; self.checkedAt = checkedAt; self.failureStage = failureStage
        self.nextTryAt = nextTryAt; self.throttleScope = throttleScope
    }
}

/// An allowance shared with other products.
public struct UsagePool: Codable, Equatable, Sendable {
    public enum Basis: String, Codable, Sendable { case verified, suspected }
    public var id: String
    public var basis: Basis
    public init(id: String, basis: Basis) { self.id = id; self.basis = basis }
}

// MARK: - what Claude says, as a record

/// One of Claude's limits as a program heard it: a share in percent and when it resets.
public struct ClaudeMeter: Equatable, Sendable {
    public enum Limit: Equatable, Sendable { case fiveHour, weekly }
    public var limit: Limit
    /// "all", or a model's (`scope(model:)`).
    public var scope: String
    public var state: UsageWindow.State
    /// 0…100 as it was said (more, past a limit); nil: not said.
    public var usedPercent: Double?
    public var resetsAt: Date?
    /// Claude refuses to go past it now, and why.
    public var refusal: RefusalReason?

    public init(_ limit: Limit, scope: String = UsageWindow.everything, state: UsageWindow.State = .active, usedPercent: Double? = nil, resetsAt: Date? = nil,
                refusal: RefusalReason? = nil) {
        self.limit = limit; self.scope = scope; self.state = state; self.usedPercent = usedPercent; self.resetsAt = resetsAt; self.refusal = refusal
    }

    /// The scope of a limit of one model, from the name it is shown by: "Sonnet 4.5" is "model:sonnet-4-5" (agent-usage's own rule).
    /// nil: nothing in the name can be in one.
    public static func scope(model name: String) -> String? {
        var out = ""
        for c in name.unicodeScalars {
            if c.isASCII, c.properties.isAlphabetic || (48...57).contains(c.value) { out.unicodeScalars.append(c) } else if !out.isEmpty, !out.hasSuffix("-") { out += "-" }
            if out.utf8.count >= 40 { break }
        }
        while out.hasSuffix("-") { out.removeLast() }
        return out.isEmpty ? nil : "model:" + out.lowercased()
    }

    /// The limit as the contract writes it. nil: nothing was said about it (no share, no reset, no refusal), so an older
    /// observation keeps its place and its own time.
    public func window(observedAt: UTCInstant, timeBasis: TimeBasis, source: UsageSource) -> UsageWindow? {
        var w = UsageWindow(id: limit == .fiveHour ? UsageWindow.fiveHour : UsageWindow.weekly, scope: scope,
                            cadence: .fixed(seconds: limit == .fiveHour ? 18_000 : 604_800), state: state, observedAt: observedAt, timeBasis: timeBasis, source: source)
        if state == .inapplicable { return w }
        w.refusal = refusal
        if let p = usedPercent, p >= 0, p < 1e9 {
            // (rounded once, in ten-thousandths of a percent, so that the three always add up: 7.000000000000001 is 7)
            let parts = Int((p * 10_000).rounded())
            w.used = Self.exact(parts); w.limit = ExactDecimal(100); w.remaining = Self.exact(max(0, 1_000_000 - parts))
        }
        if state == .idle { w.reset = .none } else if let at = resetsAt.flatMap(UTCInstant.init) { w.reset = .at(at) }
        return w.used == nil && w.reset == .notSaid && refusal == nil ? nil : w
    }

    private static func exact(_ tenThousandths: Int) -> ExactDecimal? {
        var fraction = String(String(10_000 + tenThousandths % 10_000).dropFirst())
        while fraction.hasSuffix("0") { fraction.removeLast() }
        return ExactDecimal(String(tenThousandths / 10_000) + (fraction.isEmpty ? "" : "." + fraction))
    }
}

extension UsageRecord {
    /// What a source answered about a Claude seat at `at`. nil: none of the meters says anything, or `at` is no time.
    public static func claude(_ seat: SeatKey, meters: [ClaudeMeter], credits: [UsageCredit] = [], source: UsageSource = .claudeCode, timeBasis: TimeBasis = .capture,
                              at: Date, producerVersion: String = UsageExchange.libraryVersion, verifiedIdentity: String? = nil) -> UsageRecord? {
        guard let when = UTCInstant(at) else { return nil }
        let windows = meters.compactMap { $0.window(observedAt: when, timeBasis: timeBasis, source: source) }
        guard !windows.isEmpty else { return nil }
        return UsageRecord(seat: seat, producerVersion: producerVersion, windows: windows, credits: credits,
                           checks: [SourceCheck(source: source, outcome: .ok, checkedAt: when)], verifiedIdentity: verifiedIdentity)
    }

    /// That asking a source gave nothing. The numbers there are keep their own time.
    public static func failed(_ seat: SeatKey, product: Product = .claude, source: UsageSource = .claudeCode, outcome: SourceCheck.Outcome, stage: String? = nil,
                              nextTryAt: Date? = nil, at: Date, producerVersion: String = UsageExchange.libraryVersion) -> UsageRecord? {
        guard let when = UTCInstant(at) else { return nil }
        return UsageRecord(seat: seat, product: product, producerVersion: producerVersion,
                           checks: [SourceCheck(source: source, outcome: outcome, checkedAt: when, failureStage: stage, nextTryAt: nextTryAt.flatMap(UTCInstant.init))])
    }
}
