// AgentUsageDirect · purchases: a register of dated evidence and what it resolves to (agent-usage's
// contract/v2/subscription.schema.json, register version 1). Private to its owner: nothing here goes in a usage record.
//
// A date is text as the contract writes it ("2026-12-01"), beside the zone it is meant in; an instant is a UTCInstant.

import AgentUsageExchange
import Foundation
import ProfileCore

public struct SubscriptionRegister: Codable, Equatable, Sendable {
    public struct Subscription: Codable, Equatable, Sendable {
        public var id: String, vendor: String
        public var product: Product
        /// Where it was bought ("web", "app-store").
        public var channel: String?
        public init(id: String, vendor: String, product: Product, channel: String? = nil) { self.id = id; self.vendor = vendor; self.product = product; self.channel = channel }
    }
    /// What the caller is about to decide: only the gaps that matter for it come back.
    public enum Purpose: String, Codable, Sendable { case coverage, reminder, costProjection = "cost_projection" }

    public private(set) var registerVersion = 1
    public var subscription: Subscription
    public var grants: [SubscriptionGrant]
    public var facts: [SubscriptionFact]
    public var asOf: UTCInstant
    public var purpose: Purpose

    public init(subscription: Subscription, grants: [SubscriptionGrant] = [], facts: [SubscriptionFact] = [], asOf: UTCInstant, purpose: Purpose) {
        self.subscription = subscription; self.grants = grants; self.facts = facts; self.asOf = asOf; self.purpose = purpose
    }
}

public enum SubscriptionOrigin: String, Codable, Sendable { case provider, `operator`, receipt, legacy, estimate }

/// An end in the one form it was stated in.
public enum SubscriptionEnd: Codable, Equatable, Sendable {
    case lastCoveredDay(String)
    /// The first day that isn't covered.
    case endsOn(String)
    case endsAt(UTCInstant)
    case lastCoveredMonth(String)

    enum Key: String, CodingKey, CaseIterable { case lastCoveredDay, endsOn, endsAt, lastCoveredMonth }

    /// nil: none of the four is there.
    static func among(_ c: KeyedDecodingContainer<Key>) throws -> SubscriptionEnd? {
        if let d = try c.decodeIfPresent(String.self, forKey: .lastCoveredDay) { return .lastCoveredDay(d) }
        if let d = try c.decodeIfPresent(String.self, forKey: .endsOn) { return .endsOn(d) }
        if let i = try c.decodeIfPresent(UTCInstant.self, forKey: .endsAt) { return .endsAt(i) }
        return try c.decodeIfPresent(String.self, forKey: .lastCoveredMonth).map(SubscriptionEnd.lastCoveredMonth)
    }
    public init(from decoder: any Decoder) throws {
        guard let e = try Self.among(decoder.container(keyedBy: Key.self)) else {
            throw DecodingError.dataCorrupted(.init(codingPath: decoder.codingPath, debugDescription: "not an end"))
        }
        self = e
    }
    public func encode(to encoder: any Encoder) throws {
        var c = encoder.container(keyedBy: Key.self)
        switch self {
        case .lastCoveredDay(let d): try c.encode(d, forKey: .lastCoveredDay)
        case .endsOn(let d): try c.encode(d, forKey: .endsOn)
        case .endsAt(let i): try c.encode(i, forKey: .endsAt)
        case .lastCoveredMonth(let m): try c.encode(m, forKey: .lastCoveredMonth)
        }
    }
}

public enum SubscriptionPrice: Codable, Equatable, Sendable {
    /// This user isn't charged. Not the same as an amount of 0.
    case notBilled
    /// `interval`: what one amount pays for ("month", "year").
    case amount(ExactDecimal, currency: String? = nil, interval: String? = nil, quantity: Int? = nil)

    private enum Key: String, CodingKey { case notBilled, amount, currency, interval, quantity }
    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: Key.self)
        if try c.decodeIfPresent(Bool.self, forKey: .notBilled) == true { self = .notBilled; return }
        self = .amount(try c.decode(ExactDecimal.self, forKey: .amount), currency: try c.decodeIfPresent(String.self, forKey: .currency),
                       interval: try c.decodeIfPresent(String.self, forKey: .interval), quantity: try c.decodeIfPresent(Int.self, forKey: .quantity))
    }
    public func encode(to encoder: any Encoder) throws {
        var c = encoder.container(keyedBy: Key.self)
        switch self {
        case .notBilled: try c.encode(true, forKey: .notBilled)
        case let .amount(a, currency, interval, quantity):
            try c.encode(a, forKey: .amount); try c.encodeIfPresent(currency, forKey: .currency)
            try c.encodeIfPresent(interval, forKey: .interval); try c.encodeIfPresent(quantity, forKey: .quantity)
        }
    }
}

/// Who may use what was bought, and for how long.
public struct SubscriptionGrant: Codable, Equatable, Sendable {
    public var id: String, subscriptionId: String
    public var seatKey: SeatKey?
    public var pool: String?
    public var product: Product
    public var startsOn: String?
    public var startsAt: UTCInstant?
    public var end: SubscriptionEnd?
    public var zone: String?
    public var origin: SubscriptionOrigin
    public var recordedAt: UTCInstant

    public init(id: String, subscriptionId: String, seatKey: SeatKey? = nil, pool: String? = nil, product: Product, startsOn: String? = nil, startsAt: UTCInstant? = nil,
                end: SubscriptionEnd? = nil, zone: String? = nil, origin: SubscriptionOrigin, recordedAt: UTCInstant) {
        self.id = id; self.subscriptionId = subscriptionId; self.seatKey = seatKey; self.pool = pool; self.product = product; self.startsOn = startsOn
        self.startsAt = startsAt; self.end = end; self.zone = zone; self.origin = origin; self.recordedAt = recordedAt
    }

    private enum Key: String, CodingKey { case id, subscriptionId, seatKey, pool, product, startsOn, startsAt, zone, origin, recordedAt }
    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: Key.self)
        id = try c.decode(String.self, forKey: .id); subscriptionId = try c.decode(String.self, forKey: .subscriptionId)
        seatKey = try c.decodeIfPresent(SeatKey.self, forKey: .seatKey); pool = try c.decodeIfPresent(String.self, forKey: .pool)
        product = try c.decode(Product.self, forKey: .product); startsOn = try c.decodeIfPresent(String.self, forKey: .startsOn)
        startsAt = try c.decodeIfPresent(UTCInstant.self, forKey: .startsAt); zone = try c.decodeIfPresent(String.self, forKey: .zone)
        origin = try c.decode(SubscriptionOrigin.self, forKey: .origin); recordedAt = try c.decode(UTCInstant.self, forKey: .recordedAt)
        end = try SubscriptionEnd.among(decoder.container(keyedBy: SubscriptionEnd.Key.self))
    }
    public func encode(to encoder: any Encoder) throws {
        var c = encoder.container(keyedBy: Key.self)
        try c.encode(id, forKey: .id); try c.encode(subscriptionId, forKey: .subscriptionId); try c.encodeIfPresent(seatKey, forKey: .seatKey)
        try c.encodeIfPresent(pool, forKey: .pool); try c.encode(product, forKey: .product); try c.encodeIfPresent(startsOn, forKey: .startsOn)
        try c.encodeIfPresent(startsAt, forKey: .startsAt); try c.encodeIfPresent(zone, forKey: .zone); try c.encode(origin, forKey: .origin)
        try c.encode(recordedAt, forKey: .recordedAt)
        try end?.encode(to: encoder)
    }
}

/// What a fact says: a word, a date or an instant as text, a price, an end; or nothing any more.
public enum SubscriptionValue: Codable, Equatable, Sendable {
    /// "automatic", "personal", "2026-12-23", "2026-12-23T09:00:00Z", …
    case text(String)
    case price(SubscriptionPrice)
    case end(SubscriptionEnd)
    /// Takes back what this origin said.
    case takenBack

    public init(from decoder: any Decoder) throws {
        let c = try decoder.singleValueContainer()
        if c.decodeNil() { self = .takenBack } else if let s = try? c.decode(String.self) { self = .text(s) } else if let e = try? c.decode(SubscriptionEnd.self) { self = .end(e) } else {
            self = .price(try c.decode(SubscriptionPrice.self))
        }
    }
    public func encode(to encoder: any Encoder) throws {
        var c = encoder.singleValueContainer()
        switch self {
        case .text(let s): try c.encode(s)
        case .price(let p): try c.encode(p)
        case .end(let e): try c.encode(e)
        case .takenBack: try c.encodeNil()
        }
    }
}

/// One dated statement.
public struct SubscriptionFact: Codable, Equatable, Sendable {
    public enum Field: String, Codable, Sendable {
        case renewal, payer, price, cancellationRequested = "cancellation_requested", effectiveEnd = "effective_end", paidThrough = "paid_through"
        case nextRenewal = "next_renewal", access
    }
    public var subscriptionId: String
    public var grantId: String?
    public var field: Field
    public var value: SubscriptionValue
    public var origin: SubscriptionOrigin
    /// A date in `zone`, or an instant.
    public var effectiveFrom: String?, effectiveUntil: String?
    public var zone: String?
    public var recordedAt: UTCInstant
    /// Goes up with every correction by one origin of one field.
    public var revision: Int

    public init(subscriptionId: String, grantId: String? = nil, field: Field, value: SubscriptionValue, origin: SubscriptionOrigin, effectiveFrom: String? = nil,
                effectiveUntil: String? = nil, zone: String? = nil, recordedAt: UTCInstant, revision: Int) {
        self.subscriptionId = subscriptionId; self.grantId = grantId; self.field = field; self.value = value; self.origin = origin
        self.effectiveFrom = effectiveFrom; self.effectiveUntil = effectiveUntil; self.zone = zone; self.recordedAt = recordedAt; self.revision = revision
    }
}

public struct SubscriptionResult: Codable, Equatable, Sendable {
    public enum Renewal: String, Codable, Sendable { case automatic, manual, willNotRenew = "will_not_renew", fixedTerm = "fixed_term", unknown }
    public enum Coverage: String, Codable, Sendable { case covered, ended, unknown, needsReview = "needs_review" }
    public enum Access: String, Codable, Sendable { case active, limited, grace, suspended, revoked, ended }
    public enum Payer: String, Codable, Sendable { case personal, organization, sponsor }
    /// A possible question, never a reason to block.
    public enum Missing: String, Codable, Sendable {
        case renewal = "renewal_unknown", end = "end_unknown", renewalDate = "renewal_date_unknown", payer = "payer_unknown", price = "price_unknown", currency = "currency_unknown"
    }
    /// Explicit statements that disagree.
    public struct Review: Codable, Equatable, Sendable {
        public struct Candidate: Codable, Equatable, Sendable {
            public var origin: SubscriptionOrigin
            public var value: SubscriptionValue
            public var recordedAt: UTCInstant
        }
        public var field: String
        public var candidates: [Candidate]
    }
    /// One seat or pool on its own, when there are several.
    public struct Subject: Codable, Equatable, Sendable {
        public var seatKey: SeatKey?
        public var pool: String?
        public var product: Product
        public var projectedCoverage: Coverage
        public var coveredUntilExclusive: UTCInstant?
    }
    public var subscriptionId: String
    public var renewal: Renewal
    public var renewalOrigin: SubscriptionOrigin?
    public var projectedCoverage: Coverage
    public var coveredUntilExclusive: UTCInstant?
    /// The end as stated, when it has no exact instant.
    public var coveredThrough: SubscriptionEnd?
    /// Present when the end is no more than an old setting or an estimate.
    public var coverageOrigin: SubscriptionOrigin?
    /// A date, an instant, or "none".
    public var expectedNextRenewal: String?
    public var access: Access?
    public var accessOrigin: SubscriptionOrigin?
    public var payer: Payer?
    public var payerOrigin: SubscriptionOrigin?
    public var price: SubscriptionPrice?
    public var priceOrigin: SubscriptionOrigin?
    public var missingFields: [Missing]
    public var needsReview: [Review]
    public var subjects: [Subject]?
}
