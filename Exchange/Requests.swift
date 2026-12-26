// AgentUsageExchange · what is asked of the library and the smaller answers, each a type of its own.

import Foundation
import ProfileCore

/// What names a seat.
public enum SeatSubject: Encodable, Equatable, Sendable {
    /// The vendor's own stable ids. Claude needs both.
    case account(vendor: String, id: String, organization: String?)
    /// This Mac's profile of a product that names no account. Never compared with another Mac's.
    case local(vendor: String, product: Product, profile: String)
    /// A name a person chose.
    case named(vendor: String, slug: String)

    private enum Key: String, CodingKey { case kind, vendor, accountId, organizationId, product, profile, slug }
    public func encode(to encoder: any Encoder) throws {
        var c = encoder.container(keyedBy: Key.self)
        switch self {
        case let .account(vendor, id, organization):
            try c.encode("account", forKey: .kind); try c.encode(vendor, forKey: .vendor); try c.encode(id, forKey: .accountId)
            try c.encodeIfPresent(organization, forKey: .organizationId)
        case let .local(vendor, product, profile):
            try c.encode("local", forKey: .kind); try c.encode(vendor, forKey: .vendor); try c.encode(product, forKey: .product); try c.encode(profile, forKey: .profile)
        case let .named(vendor, slug):
            try c.encode("named", forKey: .kind); try c.encode(vendor, forKey: .vendor); try c.encode(slug, forKey: .slug)
        }
    }
}

public struct UsageProvider: Codable, Equatable, Sendable {
    public var vendor: String
    public var product: Product
    public var source: UsageSource
    /// Reading it starts no program.
    public var passive: Bool
    public var verifiedIdentity: Bool
}

/// A product found on this Mac.
public struct UsageSourceFound: Decodable, Equatable, Sendable {
    public var provider: UsageProvider
    /// As a person would write it ("~/.claude-work"). It may be a private name: for this Mac's eyes, never in a record.
    public var folder: String
    public var seatKey: SeatKey?

    private enum Key: String, CodingKey { case folder, seatKey }
    public init(from decoder: any Decoder) throws {
        provider = try UsageProvider(from: decoder)
        let c = try decoder.container(keyedBy: Key.self)
        folder = try c.decode(String.self, forKey: .folder); seatKey = try c.decodeIfPresent(SeatKey.self, forKey: .seatKey)
    }
}

public struct FolderSeat: Codable, Equatable, Sendable {
    public enum Problem: String, Codable, Sendable {
        case noRecord = "no_record", missingAccountID = "missing_account_id", missingOrganizationID = "missing_organization_id", invalidID = "invalid_id"
    }
    public var seatKey: SeatKey?
    public var problem: Problem?
}

public struct PeerSeats: Codable, Equatable, Sendable {
    public struct Seat: Codable, Equatable, Sendable {
        public var vendor: String
        public var product: Product
        public var seatKey: SeatKey
        /// The age of the peers' newest reading; nil: they only know that asking gave none.
        public var ageSeconds: Int?
        public var freshness: UsageFreshness?
    }
    public var asOf: UTCInstant
    /// By product, then key.
    public var seats: [Seat]
}

public struct LockPath: Codable, Equatable, Sendable {
    public var path: String
    public var directory: String
}

public enum PublishOutcome: Equatable, Sendable {
    case published
    case refused(Reason)

    public enum Reason: String, Codable, Sendable {
        // the library's
        /// The folder names another seat than the record now.
        case identityChanged = "identity_changed"
        /// A newer version of the exchange wrote the file that is there; it stays.
        case newerFormat = "newer_format"
        case invalidRecord = "invalid_record", storeUnavailable = "store_unavailable"
        // this side's
        /// The proof is another seat's than the record's.
        case anotherSeat
        /// The record has numbers, and the folder's word alone doesn't prove whose.
        case notProven
        case readOnly
    }
}

public struct RefreshRequest: Equatable, Sendable {
    public enum Source: Equatable, Sendable {
        /// The installed `claude` (its full path) on a folder of this user's.
        case claudeCode(claude: String, folder: ClaudeCodeFolder)
        /// Codex's own session files; nil: the usual folder. (Not in the minimal library; nor is the next.)
        case codexSessions(folder: String?)
        /// Antigravity's own command (`agy`, its full path), run with `home` as its HOME; nil: the exchange's (`Configuration.home`).
        /// Each home is a seat of its own.
        case antigravity(agy: String, home: String? = nil)
    }
    public var source: Source
    /// Refused (`identityChanged`) when the source is on another seat.
    public var seat: SeatKey?
    /// A reading younger than this is enough, unless `isManual`.
    public var maxAge: Duration
    /// A person asked. The provider's "not before …" holds all the same.
    public var isManual: Bool
    /// For another program that is asking; and for the source itself.
    public var wait: Duration, timeout: Duration
    /// An allowance several products share.
    public var quotaDomain: String?

    public init(_ source: Source, seat: SeatKey? = nil, maxAge: Duration = .seconds(300), isManual: Bool = false, wait: Duration = .seconds(30),
                timeout: Duration = .seconds(30), quotaDomain: String? = nil) {
        self.source = source; self.seat = seat; self.maxAge = maxAge; self.isManual = isManual; self.wait = wait; self.timeout = timeout; self.quotaDomain = quotaDomain
    }

    var product: Product {
        switch source {
        case .claudeCode: .claude
        case .codexSessions: .codex
        case .antigravity: .antigravity
        }
    }
}

// MARK: - the wire

struct Home: Encodable { var home: String }
struct Key: Decodable { var seatKey: SeatKey }
/// No `machineId`, no member: the library then takes this Mac's own.
struct LocalSeatKeyRequest: Encodable { var vendor: String; var product: Product; var profile: String; var machineId: String? }
struct Providers: Decodable { var providers: [UsageProvider] }
struct Found: Decodable { var sources: [UsageSourceFound] }
struct Observed: Decodable { var published: Bool; var reason: PublishOutcome.Reason? }
struct Peek: Encodable { var now: Date; var seatKey: SeatKey; var product: Product; var maxAgeSecs: Double; var ownerRoot: String?; var peerRoots: [String] }
struct Peers: Encodable { var now: Date; var ownerRoot: String; var peerRoots: [String]; var maxAgeSecs: Double }
struct Observe: Encodable { var now: Date; var ownerRoot: String; var record: UsageRecord; var identity: Identity }
struct LockRequest: Encodable { var seatKey: SeatKey; var product: Product; var quotaDomain: String? }
/// Any seat will do to be told the folder: one no program has.
struct NamedLockRequest: Encodable { var seatKey = "anthropic/named-sign-in", product = Product.claude }

/// The default folder is run with no CLAUDE_CONFIG_DIR at all: null, and said so.
struct FolderRequest: Encodable {
    let folder: ClaudeCodeFolder
    init(_ folder: ClaudeCodeFolder) { self.folder = folder }
    private enum Key: String, CodingKey { case configDir, home }
    func encode(to encoder: any Encoder) throws {
        var c = encoder.container(keyedBy: Key.self)
        try c.encode(folder.isDefault ? nil : folder.path, forKey: .configDir); try c.encode(folder.home, forKey: .home)
    }
}

struct Identity: Encodable {
    let proof: SeatProof
    init(_ proof: SeatProof) { self.proof = proof }
    private enum Key: String, CodingKey { case verifiedSeatKey, claudeConfigDir, home }
    func encode(to encoder: any Encoder) throws {
        var c = encoder.container(keyedBy: Key.self)
        switch proof.basis {
        case .provider: try c.encode(proof.seat, forKey: .verifiedSeatKey)
        case .bracket(let f), .folder(let f): try c.encode(f.isDefault ? nil : f.path, forKey: .claudeConfigDir); try c.encode(f.home, forKey: .home)
        }
    }
}

struct Refresh: Encodable {
    var now: Date
    var ownerRoot: String
    var peerRoots: [String]
    var maxAgeSecs: Double
    var manual: Bool
    var waitSecs: Double, timeoutSecs: Double
    var seatKey: SeatKey?
    var product: Product
    var quotaDomain: String?
    /// nil: nothing is asked. Then the library must be given a `seatKey`, which it takes from the source otherwise.
    var source: Source?

    struct Source: Encodable {
        let source: RefreshRequest.Source, home: String
        private enum Key: String, CodingKey { case kind, claude, configDir, home, folder, agy }
        func encode(to encoder: any Encoder) throws {
            var c = encoder.container(keyedBy: Key.self)
            switch source {
            case let .claudeCode(claude, folder):
                try c.encode("claude_code", forKey: .kind); try c.encode(claude, forKey: .claude)
                try c.encode(folder.isDefault ? nil : folder.path, forKey: .configDir); try c.encode(folder.home, forKey: .home)
            case .codexSessions(let folder):
                try c.encode("codex_sessions", forKey: .kind); try c.encodeIfPresent(folder, forKey: .folder); try c.encode(home, forKey: .home)
            case let .antigravity(agy, own):
                try c.encode("antigravity_cli", forKey: .kind); try c.encode(agy, forKey: .agy); try c.encode(own ?? home, forKey: .home)
            }
        }
    }

    init(_ r: RefreshRequest, _ c: UsageExchange.Configuration, wait: Duration) {
        now = c.clock(); ownerRoot = c.owner.path; peerRoots = c.resolvedPeers().map(\.path); maxAgeSecs = r.maxAge.seconds; manual = r.isManual
        waitSecs = wait.seconds; timeoutSecs = r.timeout.seconds; seatKey = r.seat; product = r.product; quotaDomain = r.quotaDomain
        source = c.isReadOnly ? nil : Source(source: r.source, home: c.home)
    }
}
