// AgentUsageDirect · one direct read: what is asked, and what came of it. No token is in either.

import AgentUsageExchange
import Foundation
import ProfileCore

/// Claude's usage as the provider's reply gives it, and as the reader keeps it: shares in percent, amounts exact.
public struct DirectReading: Codable, Equatable, Sendable {
    public struct Scoped: Codable, Equatable, Sendable {
        /// A model's name as it is shown ("Sonnet 4.5").
        public var name: String
        public var percent: Double?
        public var resetsAt: Date?
        public init(name: String, percent: Double?, resetsAt: Date?) { self.name = name; self.percent = percent; self.resetsAt = resetsAt }
    }
    public struct Credits: Codable, Equatable, Sendable {
        public var enabled: Bool
        public var used: ExactDecimal?, cap: ExactDecimal?
        public var currency: String?
        /// Out of credits, or the monthly cap is reached.
        public var out: Bool
        /// When the amount was last seen going up.
        public var spentAt: Date?
        public init(enabled: Bool, used: ExactDecimal? = nil, cap: ExactDecimal? = nil, currency: String? = nil, out: Bool = false, spentAt: Date? = nil) {
            self.enabled = enabled; self.used = used; self.cap = cap; self.currency = currency; self.out = out; self.spentAt = spentAt
        }
    }
    public var fiveHour: Double?
    public var fiveHourResets: Date?
    public var weekly: Double?
    public var weeklyResets: Date?
    public var fetchedAt: Date
    /// Where the numbers came from, in the app's own word for it.
    public var source: String
    public var scoped: [Scoped]
    public var credits: Credits?
    /// The plan has no 5-hour limit: only the week counts.
    public var noFiveHour: Bool

    public init(fiveHour: Double? = nil, fiveHourResets: Date? = nil, weekly: Double? = nil, weeklyResets: Date? = nil, fetchedAt: Date, source: String,
                scoped: [Scoped] = [], credits: Credits? = nil, noFiveHour: Bool = false) {
        self.fiveHour = fiveHour; self.fiveHourResets = fiveHourResets; self.weekly = weekly; self.weeklyResets = weeklyResets
        self.fetchedAt = fetchedAt; self.source = source; self.scoped = scoped; self.credits = credits; self.noFiveHour = noFiveHour
    }

    /// The reading as a record to publish for `seat`. `source`: who measured it. `withCredits`: they were read with it (ones carried on
    /// from an older reading aren't this one's to publish). nil: it says nothing about any limit.
    public func record(for seat: SeatKey, source: UsageSource = .subscriptionAPI, withCredits: Bool, producerVersion: String = UsageExchange.libraryVersion) -> UsageRecord? {
        // (the provider dates its own reply; a program that passes numbers on is known by its receipt only)
        let basis = source == .subscriptionAPI ? TimeBasis.source : .capture
        var meters = [ClaudeMeter(.fiveHour, state: noFiveHour ? .inapplicable : fiveHour == 0 && fiveHourResets == nil ? .idle : .active, usedPercent: fiveHour, resetsAt: fiveHourResets),
                      ClaudeMeter(.weekly, usedPercent: weekly, resetsAt: weeklyResets)]
        for s in scoped {
            guard let scope = ClaudeMeter.scope(model: s.name), !meters.contains(where: { $0.scope == scope }) else { continue }
            meters.append(ClaudeMeter(.weekly, scope: scope, usedPercent: s.percent, resetsAt: s.resetsAt))
        }
        var balances: [UsageCredit] = []
        if withCredits, let c = credits, let at = UTCInstant(fetchedAt) {
            var b = UsageCredit(id: "extra_usage", enabled: c.enabled, exhausted: c.out, observedAt: at, timeBasis: basis, source: source)
            // (amounts only with a currency to read them in)
            if let currency = c.currency?.uppercased(), currency.utf8.count == 3, currency.utf8.allSatisfy({ (0x41...0x5A).contains($0) }) {
                b.used = c.used; b.limit = c.cap
                if b.used != nil || b.limit != nil { b.currency = currency }
            }
            balances = [b]
        }
        return .claude(seat, meters: meters, credits: balances, source: source, timeBasis: basis, at: fetchedAt, producerVersion: producerVersion)
    }
}

public struct DirectReadRequest: Encodable, Equatable, Sendable {
    /// A folder several programs share so that a seat is read once. The library's alone: give it one of its own.
    public struct Cache: Encodable, Equatable, Sendable {
        public var dir: String
        /// The seat the numbers are filed under, in the app's words, and its ids: a token of another account reads nothing.
        public var key: String
        public var account: String
        public var organization: String?
        /// The sign-in known to be the seat's (`keyHash8`): nothing more is asked about one with this key.
        public var signInKey: String?
        public var maxAge: Double?, attemptGap: Double?, lockWaitSecs: Double?
        public var force: Bool

        public init(dir: String, key: String, account: String, organization: String?, signInKey: String? = nil, maxAge: Double? = nil, attemptGap: Double? = nil,
                    lockWaitSecs: Double? = nil, force: Bool = false) {
            self.dir = dir; self.key = key; self.account = account; self.organization = organization; self.signInKey = signInKey
            self.maxAge = maxAge; self.attemptGap = attemptGap; self.lockWaitSecs = lockWaitSecs; self.force = force
        }
    }
    /// nil: when the read is made, by the exchange's clock.
    public var now: Date?
    public var timeoutSecs: Double
    public var userAgent: String?
    /// How the app names the provider's endpoint as a source.
    public var source: String?
    /// The account and the plan are looked up too.
    public var profile: Bool
    /// The busy backoff so far, as the last result gave it.
    public var backoffSecs: Double
    public var cache: Cache?

    public init(now: Date? = nil, timeoutSecs: Double = 20, userAgent: String? = nil, source: String? = nil, profile: Bool = false, backoffSecs: Double = 0, cache: Cache? = nil) {
        self.now = now; self.timeoutSecs = timeoutSecs; self.userAgent = userAgent; self.source = source; self.profile = profile
        self.backoffSecs = backoffSecs; self.cache = cache
    }
}

/// Why a read, by whichever way, gave no numbers.
public enum ReadFailure: Codable, Equatable, Sendable {
    /// The provider refused the sign-in.
    case signInRejected
    case busy
    case http(Int)
    case offline
    case network(String)
    case unexpectedReply
    /// There is no sign-in to ask with any more.
    case signInGone
    /// Claude Code answered, with no limits at all.
    case noLimits

    private enum Key: String, CodingKey { case kind, httpStatus, message }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: Key.self), kind = try c.decode(String.self, forKey: .kind)
        switch kind {
        case "signInRejected": self = .signInRejected
        case "busy": self = .busy
        case "http": self = .http(try c.decode(Int.self, forKey: .httpStatus))
        case "offline": self = .offline
        case "network": self = .network(try c.decode(String.self, forKey: .message))
        case "unexpectedReply": self = .unexpectedReply
        case "signInGone": self = .signInGone
        case "noLimits": self = .noLimits
        default: throw DecodingError.dataCorruptedError(forKey: .kind, in: c, debugDescription: "not a failure")
        }
    }

    public func encode(to encoder: any Encoder) throws {
        var c = encoder.container(keyedBy: Key.self)
        func kind(_ k: String) throws { try c.encode(k, forKey: .kind) }
        switch self {
        case .signInRejected: try kind("signInRejected")
        case .busy: try kind("busy")
        case .http(let status): try kind("http"); try c.encode(status, forKey: .httpStatus)
        case .offline: try kind("offline")
        case .network(let words): try kind("network"); try c.encode(words, forKey: .message)
        case .unexpectedReply: try kind("unexpectedReply")
        case .signInGone: try kind("signInGone")
        case .noLimits: try kind("noLimits")
        }
    }
}

/// What a profile reply says of a plan.
public struct PlanFacts: Codable, Equatable, Sendable {
    public enum Verdict: String, Codable, Sendable { case paid, none, unclear }
    public var orgType: String?, tier: String?, billing: String?, status: String?
    public var subscriptionCreatedAt: Date?
    public var hasMax: Bool?, hasPro: Bool?
    /// The library's own conclusion; not part of what an event carries.
    public var verdict: Verdict?

    public init(orgType: String? = nil, tier: String? = nil, billing: String? = nil, status: String? = nil, subscriptionCreatedAt: Date? = nil,
                hasMax: Bool? = nil, hasPro: Bool? = nil, verdict: Verdict? = nil) {
        self.orgType = orgType; self.tier = tier; self.billing = billing; self.status = status; self.subscriptionCreatedAt = subscriptionCreatedAt
        self.hasMax = hasMax; self.hasPro = hasPro; self.verdict = verdict
    }
}

/// The account a token answered with.
public struct DirectProfile: Codable, Equatable, Sendable {
    public var email: String?, accountId: String?, organizationId: String?, organizationName: String?
    public var plan: PlanFacts?
}

public struct DirectReadResult: Decodable, Equatable, Sendable {
    public enum Outcome: String, Decodable, Sendable {
        case ok, noSignIn, denied, unreadable
        /// Another program is reading the seat; the token is another account's; its account couldn't be looked up. (With a cache only.)
        case busyElsewhere, otherSeat, seatUnconfirmed
        // the failures (`failure` says more)
        case signInRejected, busy, http, offline, network, unexpectedReply, signInGone, noLimits
    }
    public var outcome: Outcome
    public var now: Date
    /// Which sign-in it was read with (`keyHash8`).
    public var signInKey: String?
    public var usage: DirectReading?
    public var failure: ReadFailure?
    public var profile: DirectProfile?
    public var fromCache: Bool
    public var cacheProblem: String?
    /// After "busy": when to ask again, and the backoff to give next time.
    public var nextTry: Date?
    public var backoffSecs: Double?

    private enum Key: String, CodingKey { case outcome, now, signInKey, usage, failure, profile, fromCache, cacheProblem, nextTry, backoffSecs }
    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: Key.self)
        outcome = try c.decode(Outcome.self, forKey: .outcome); now = try c.decode(Date.self, forKey: .now)
        signInKey = try c.decodeIfPresent(String.self, forKey: .signInKey); usage = try c.decodeIfPresent(DirectReading.self, forKey: .usage)
        failure = try c.decodeIfPresent(ReadFailure.self, forKey: .failure); profile = try c.decodeIfPresent(DirectProfile.self, forKey: .profile)
        fromCache = try c.decodeIfPresent(Bool.self, forKey: .fromCache) ?? false; cacheProblem = try c.decodeIfPresent(String.self, forKey: .cacheProblem)
        nextTry = try c.decodeIfPresent(Date.self, forKey: .nextTry); backoffSecs = try c.decodeIfPresent(Double.self, forKey: .backoffSecs)
    }
}
