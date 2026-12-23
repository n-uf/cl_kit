// AgentUsageDirect · the reader's words: what is told to it (events), what it asks to have done (actions), and what it shows. The
// rules behind them are the library's (agent-usage-model, claude::reader). No token is in any of them: a sign-in is known by the
// short hash of its key.

import Foundation
import ProfileCore

/// What a read is asked with: the kept sign-in's short hash, the generation it was asked in, and when. An answer hands it back.
public struct ReaderRequest: Codable, Equatable, Sendable {
    public var key: String
    public var generation: Int
    public var asked: Date
    public init(key: String, generation: Int, asked: Date) { self.key = key; self.generation = generation; self.asked = asked }
}

public enum ReaderEvent: Encodable, Equatable, Sendable {
    /// The periodic one. `statusLine`: numbers a status line file has, when it has fresh ones; `folderThere`: a folder that is gone is
    /// never read.
    case tick(now: Date, statusLine: DirectReading? = nil, folderThere: Bool = true)
    /// The folder's record was looked at: `changed`: it names another account than the last look.
    case folderLooked(changed: Bool, seen: Seat?, now: Date)
    /// The profile's settings as they are now.
    case profile(linked: Seat?, poll: TimeInterval)
    case relinked(folderMoved: Bool, now: Date)
    case folderMoved(now: Date)
    /// Read at the next tick, whatever the schedule.
    case readNow
    /// Read the sign-in again and fetch now.
    case refreshRequested
    /// What was saved last, taken over at the start.
    case adopt(DirectReading, loginEmail: String? = nil, owner: String? = nil, plan: String? = nil, renewNote: String? = nil, ownerAccount: String? = nil,
               ownerOrganization: String? = nil)
    case adoptNoPlan(since: Date)
    /// The folder's record changed while no sign-in could be read: read it now, at most every `floor`.
    case signInRecordChanged(now: Date, floor: TimeInterval)
    /// nil: the answer had no numbers, and nothing changes.
    case usageAnswer(DirectReading?, ReaderRequest, now: Date)
    case usageFailed(ReadFailure, ReaderRequest, now: Date)
    /// The account lookup's answer. `email` nil: it failed; `expected`: the address the folder's record names.
    case lookupAnswer(email: String?, ReaderRequest, expected: String?, now: Date, account: String? = nil, organization: String? = nil)
    case accountFound(email: String, key: String, expected: String?, now: Date, account: String? = nil, organization: String? = nil)
    case lookupFailed(now: Date)
    /// nil: the look at the plan failed.
    case planLooked(PlanFacts?, ReaderRequest, now: Date)
    /// Numbers to take as a good reading's.
    case numbers(DirectReading, now: Date)
    case renewRefused(note: String), renewStarted(note: String), renewEnded(note: String, generation: Int)
    /// The app's record was written.
    case written
    /// The profile was removed: nothing more is read or saved.
    case stop
    /// The sign-in was read. `DirectReader.readSignIn` tells the reader this itself.
    case signInRead(KeptSignIn, generation: Int, now: Date)

    private enum Key: String, CodingKey {
        case event, now, statusLine, folderThere, changed, seen, linked, poll, folderMoved, usage, loginEmail, owner, plan, renewNote, ownerAccount, ownerOrganization
        case since, floor, key, asked, generation, failure, email, expected, account, organization, facts, note, read
    }

    public func encode(to encoder: any Encoder) throws {
        var c = encoder.container(keyedBy: Key.self)
        func name(_ n: String, now: Date? = nil) throws { try c.encode(n, forKey: .event); try c.encodeIfPresent(now, forKey: .now) }
        func asked(_ r: ReaderRequest) throws { try c.encode(r.key, forKey: .key); try c.encode(r.generation, forKey: .generation); try c.encode(r.asked, forKey: .asked) }
        switch self {
        case let .tick(now, line, there): try name("tick", now: now); try c.encodeIfPresent(line, forKey: .statusLine); try c.encode(there, forKey: .folderThere)
        case let .folderLooked(changed, seen, now):
            try name("folderLooked", now: now); try c.encode(changed, forKey: .changed); try c.encodeIfPresent(seen.map(SeatWire.init), forKey: .seen)
        case let .profile(linked, poll): try name("profile"); try c.encodeIfPresent(linked.map(SeatWire.init), forKey: .linked); try c.encode(poll, forKey: .poll)
        case let .relinked(moved, now): try name("relinked", now: now); try c.encode(moved, forKey: .folderMoved)
        case let .folderMoved(now): try name("folderMoved", now: now)
        case .readNow: try name("readNow")
        case .refreshRequested: try name("refreshRequested")
        case let .adopt(usage, email, owner, plan, note, account, organization):
            try name("adopt"); try c.encode(usage, forKey: .usage); try c.encodeIfPresent(email, forKey: .loginEmail); try c.encodeIfPresent(owner, forKey: .owner)
            try c.encodeIfPresent(plan, forKey: .plan); try c.encodeIfPresent(note, forKey: .renewNote)
            try c.encodeIfPresent(account, forKey: .ownerAccount); try c.encodeIfPresent(organization, forKey: .ownerOrganization)
        case let .adoptNoPlan(since): try name("adoptNoPlan"); try c.encode(since, forKey: .since)
        case let .signInRecordChanged(now, floor): try name("signInRecordChanged", now: now); try c.encode(floor, forKey: .floor)
        case let .usageAnswer(usage, r, now): try name("usageAnswer", now: now); try c.encodeIfPresent(usage, forKey: .usage); try asked(r)
        case let .usageFailed(failure, r, now): try name("usageFailed", now: now); try c.encode(failure, forKey: .failure); try asked(r)
        case let .lookupAnswer(email, r, expected, now, account, organization):
            try name("lookupAnswer", now: now); try c.encodeIfPresent(email, forKey: .email); try asked(r); try c.encodeIfPresent(expected, forKey: .expected)
            try c.encodeIfPresent(account, forKey: .account); try c.encodeIfPresent(organization, forKey: .organization)
        case let .accountFound(email, key, expected, now, account, organization):
            try name("accountFound", now: now); try c.encode(email, forKey: .email); try c.encode(key, forKey: .key); try c.encodeIfPresent(expected, forKey: .expected)
            try c.encodeIfPresent(account, forKey: .account); try c.encodeIfPresent(organization, forKey: .organization)
        case let .lookupFailed(now): try name("lookupFailed", now: now)
        case let .planLooked(facts, r, now): try name("planLooked", now: now); try c.encodeIfPresent(facts, forKey: .facts); try asked(r)
        case let .numbers(usage, now): try name("numbers", now: now); try c.encode(usage, forKey: .usage)
        case .renewRefused(let note): try name("renewRefused"); try c.encode(note, forKey: .note)
        case .renewStarted(let note): try name("renewStarted"); try c.encode(note, forKey: .note)
        case let .renewEnded(note, generation): try name("renewEnded"); try c.encode(note, forKey: .note); try c.encode(generation, forKey: .generation)
        case .written: try name("written")
        case .stop: try name("stop")
        case let .signInRead(read, generation, now): try name("signInRead", now: now); try c.encode(read, forKey: .read); try c.encode(generation, forKey: .generation)
        }
    }
}

/// A seat as the library takes one: no more than its ids and address.
struct SeatWire: Encodable {
    var account: String, organization: String?, email: String?
    init(_ s: Seat) { account = s.account; organization = s.organization; email = s.email }
}

/// The sign-in as it was last read, without the sign-in.
public enum KeptSignIn: Codable, Equatable, Sendable {
    /// `key`: its short hash (`DirectCredential.keyHash8`).
    case signedIn(key: String, expiresAt: Date?, plan: String?)
    case notFound, denied, unreadable

    init(_ s: DirectSignIn) {
        switch s {
        case .signedIn(let c): self = .signedIn(key: c.keyHash8, expiresAt: c.expiresAt, plan: c.plan)
        case .notFound: self = .notFound
        case .denied: self = .denied
        case .unreadable: self = .unreadable
        }
    }

    private enum Key: String, CodingKey { case kind, key, expiresAt, plan }
    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: Key.self)
        switch try c.decode(String.self, forKey: .kind) {
        case "token": self = .signedIn(key: try c.decode(String.self, forKey: .key), expiresAt: try c.decodeIfPresent(Date.self, forKey: .expiresAt), plan: try c.decodeIfPresent(String.self, forKey: .plan))
        case "notFound": self = .notFound
        case "denied": self = .denied
        case "unreadable": self = .unreadable
        default: throw DecodingError.dataCorruptedError(forKey: .kind, in: c, debugDescription: "not a sign-in read")
        }
    }
    public func encode(to encoder: any Encoder) throws {
        var c = encoder.container(keyedBy: Key.self)
        switch self {
        case let .signedIn(key, expiresAt, plan):
            try c.encode("token", forKey: .kind); try c.encode(key, forKey: .key); try c.encodeIfPresent(expiresAt, forKey: .expiresAt); try c.encodeIfPresent(plan, forKey: .plan)
        case .notFound: try c.encode("notFound", forKey: .kind)
        case .denied: try c.encode("denied", forKey: .kind)
        case .unreadable: try c.encode("unreadable", forKey: .kind)
        }
    }
}

/// What the app is to do, in the order given.
public enum ReaderAction: Decodable, Equatable, Sendable {
    /// `DirectReader.readSignIn(generation:)`.
    case readSignIn(generation: Int)
    /// The reader does these two itself (`DirectReader` keeps the credential, or lets it go): they are never in a step it returns.
    case keepSignIn, forgetSignIn
    /// Look up the kept sign-in's account: answered as `.lookupAnswer`.
    case lookUp(ReaderRequest)
    /// `DirectReader.fetchUsage(_:)`.
    case fetchUsage(ReaderRequest)
    /// Look at the kept sign-in's plan: answered as `.planLooked`.
    case lookUpPlan(ReaderRequest)
    case noPlanBegan(since: Date), planBack
    /// The direct read failed: ask Claude Code for the same numbers (`UsageExchange.refresh`), answered with this request.
    case askThroughClaude(ReaderRequest)
    /// `DirectReader.mayRenewByItself` says whether.
    case considerRenew
    /// Numbers were taken: the app's alerts for them.
    case numbersTaken(DirectReading, creditsBefore: DirectReading.Credits?, now: Date)
    /// Read at this time, when a full limit resets; nil: no longer.
    case planResetRead(Date?)
    /// The folder signed in to another account: what was said about the old one is over.
    case startedOver
    case lookAfresh, signInNotThereYet, recordChanged
    /// Save the app's record, and the reader (`DirectReader.save()`).
    case save
    /// Tick again now.
    case tick
    /// One this version doesn't know, by its name.
    case other(String)

    private enum Key: String, CodingKey { case action, generation, since, usage, creditsBefore, now, at }
    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: Key.self), name = try c.decode(String.self, forKey: .action)
        switch name {
        case "readSignIn": self = .readSignIn(generation: try c.decode(Int.self, forKey: .generation))
        case "keepSignIn": self = .keepSignIn
        case "forgetSignIn": self = .forgetSignIn
        case "lookUp": self = .lookUp(try ReaderRequest(from: decoder))
        case "fetchUsage": self = .fetchUsage(try ReaderRequest(from: decoder))
        case "lookUpPlan": self = .lookUpPlan(try ReaderRequest(from: decoder))
        case "noPlanBegan": self = .noPlanBegan(since: try c.decode(Date.self, forKey: .since))
        case "planBack": self = .planBack
        case "askThroughClaude": self = .askThroughClaude(try ReaderRequest(from: decoder))
        case "considerRenew": self = .considerRenew
        case "numbersTaken":
            self = .numbersTaken(try c.decode(DirectReading.self, forKey: .usage), creditsBefore: try c.decodeIfPresent(DirectReading.Credits.self, forKey: .creditsBefore),
                                 now: try c.decode(Date.self, forKey: .now))
        case "planResetRead": self = .planResetRead(try c.decodeIfPresent(Date.self, forKey: .at))
        case "startedOver": self = .startedOver
        case "lookAfresh": self = .lookAfresh
        case "signInNotThereYet": self = .signInNotThereYet
        case "recordChanged": self = .recordChanged
        case "save": self = .save
        case "tick": self = .tick
        default: self = .other(name)
        }
    }
}

/// What one event came to.
public struct ReaderStep: Decodable, Equatable, Sendable {
    public internal(set) var actions: [ReaderAction]
    /// The state's word ("ok", "failed(…)"); `ReaderView` has it taken apart.
    public let state: String
    public let failing: Bool, inFlight: Bool
}

/// The reader's intervals, in seconds. Each is optional: one that isn't given is the library's own.
public struct ReaderTiming: Codable, Equatable, Sendable {
    public var poll: Double?, signInRetry: Double?, keptSignInRetry: Double?, expiresSoon: Double?, resetRereadFloor: Double?
    public var backoffFloor: Double?, backoffCap: Double?, busyWaitCap: Double?, lookupRetry: Double?, lookupCap: Double?
    public var noPlanRecheck: Double?, noPlanRetry: Double?, planCheckFloor: Double?
    public var newSignInWindow: Double?, newSignInRetries: Int?, newSignInStep: Double?, renewSpacing: Double?
    /// How the app names the provider's endpoint as a source.
    public var endpointSource: String?

    public init(poll: Double? = nil, endpointSource: String? = nil, signInRetry: Double? = nil) {
        self.poll = poll; self.endpointSource = endpointSource; self.signInRetry = signInRetry
    }
}

/// What an app shows of the reader (`au_reader_view`).
public struct ReaderView: Decodable, Equatable, Sendable {
    public enum StateKind: String, Codable, Sendable {
        case idle, ok, noLogin, expired, denied, unreadable, rateLimited, failed, noPlan
        /// One this version doesn't know.
        case other
        public init(from decoder: any Decoder) throws { self = StateKind(rawValue: try decoder.singleValueContainer().decode(String.self)) ?? .other }
    }
    public struct Held: Decodable, Equatable, Sendable { public let usage: DirectReading, key: String }

    public let stateKind: StateKind
    /// Why, when it is `failed`.
    public let failureReason: String?
    /// The numbers kept; and a reading whose account isn't confirmed yet.
    public let usage: DirectReading?, held: Held?
    /// The numbers' account couldn't be confirmed.
    public let unconfirmed: Bool
    public let creditsAt: Date?
    /// Whose the numbers are, and which sign-in they were read with.
    public let numbersOwner: String?, numbersAccount: String?, numbersOrganization: String?, numbersKey: String?
    /// One more each time the folder or the account changes: an answer asked for in an earlier one is dropped.
    public let generation: Int
    public let stopped: Bool, renewing: Bool
    /// nil: at once.
    public let nextFetch: Date?
    public let noPlanSince: Date?
    public let plan: String?, renewNote: String?
    public let failing: Bool, inFlight: Bool, onOtherAccount: Bool, watchesSignIn: Bool
    public let resetReadAt: Date?
    public let loginEmail: String?
    public let kept: KeptSignIn?
    public let loginRejected: Bool
    public let lastLoginRead: Date?
    public let rewriteDue: Bool
    /// The intervals in effect.
    public let timing: ReaderTiming
}
