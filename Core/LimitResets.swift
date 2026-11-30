// ProfileCore · limit resets: the grants the usage reply can carry (`cedar_ember.grants[]`, asked with
// `?cedar_ember=1&skip_spend=1`), what they leave for the week, and the claim of one (its request built, its answer read).
// Pure data: nothing here sends, reads a token or a Keychain, or names an app. The app sends the request with its own
// Authorization and its own User-Agent. The endpoint is internal, so every field is optional and any shape is tolerated:
// what isn't understood is left out, never a failure.

import Foundation

/// The limit resets one usage reply offers.
public struct LimitResets: Equatable {
    /// One grant of resets.
    public struct Grant: Equatable {
        /// What a grant resets, as the reply names it (`type`); any other word is kept as it came.
        public enum Kind: Equatable {
            case session, weekly, full
            case other(String)
            /// No type given.
            case unknown

            public init(_ word: String?) {
                switch word?.lowercased() {
                case nil, ""?: self = .unknown
                case "session"?: self = .session
                case "weekly"?: self = .weekly
                case "full"?: self = .full
                case let w?: self = .other(w)
                }
            }
        }

        /// The grant's id (`id`, or `grant_id`): what a claim names. nil: the grant can't be claimed.
        public var id: String?
        public var label: String?
        /// How many resets are left (`resets_left`); nil: not said.
        public var resetsLeft: Int?
        public var kind: Kind
        /// The limits a reset clears (`clears`), as named ("seven_day", "five_hour", or a model's).
        public var clears: [String]
        /// When the grant ends (`ends_at`).
        public var endsAt: Date?
        /// It can be used now (`usable_now`); nil: not said.
        public var usableNow: Bool?
        /// Why it can't be used now (`unavailable_reason`), as given.
        public var unavailableReason: String?

        public init(id: String? = nil, label: String? = nil, resetsLeft: Int? = nil, kind: Kind = .unknown, clears: [String] = [],
                    endsAt: Date? = nil, usableNow: Bool? = nil, unavailableReason: String? = nil) {
            self.id = id; self.label = label; self.resetsLeft = resetsLeft; self.kind = kind; self.clears = clears
            self.endsAt = endsAt; self.usableNow = usableNow; self.unavailableReason = unavailableReason
        }

        /// It resets the week: of type weekly or full, or it clears seven_day.
        public var isWeek: Bool { kind == .weekly || kind == .full || clears.contains("seven_day") }
        /// It resets the 5-hour session (of type session, or it clears five_hour) and not the week.
        public var isSession: Bool { !isWeek && (kind == .session || clears.contains("five_hour")) }
        /// It resets something else (a model's own limit, a kind not known): neither the week nor the session.
        public var isOther: Bool { !isWeek && !isSession }
        /// It can be used now: the reply says so, and it has resets left (or doesn't say how many).
        public var usable: Bool { usableNow == true && (resetsLeft ?? 1) > 0 }
    }

    /// A week grant that can't be used now: why (as given) and when its grant ends, either may be missing.
    public struct Cooldown: Equatable {
        public var grant: Grant
        public var reason: String?
        public var until: Date?
        public init(grant: Grant, reason: String?, until: Date?) { self.grant = grant; self.reason = reason; self.until = until }
    }

    /// The grants, in the reply's order (at most `grantsMax`).
    public var grants: [Grant]

    public init(grants: [Grant] = []) { self.grants = grants }

    /// The largest reply read (bytes): a larger one is no answer. And the most grants, labels' and reasons' length, and
    /// the clears kept per grant.
    public static let replyMax = 1 << 20
    public static let grantsMax = 64
    public static let textMax = 200
    public static let clearsMax = 16

    /// The grants in a usage reply (`cedar_ember.grants[]`, or `grants[]` at the top). nil: no answer (not JSON, not an
    /// object, larger than `replyMax`); an answer without grants has none (`grants` empty).
    public static func decode(_ reply: Data) -> LimitResets? {
        guard reply.count <= replyMax, let j = (try? JSONSerialization.jsonObject(with: reply)) as? [String: Any] else { return nil }
        return of(j)
    }

    /// The same from a reply already parsed (the usage reply's object).
    public static func of(_ j: [String: Any]) -> LimitResets {
        let list = ((j["cedar_ember"] as? [String: Any])?["grants"] ?? j["grants"]) as? [Any] ?? []
        return LimitResets(grants: list.prefix(grantsMax).compactMap { ($0 as? [String: Any]).map(grant) })
    }

    static func grant(_ g: [String: Any]) -> Grant {
        func text(_ k: String) -> String? {
            guard let s = (g[k] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines), !s.isEmpty else { return nil }
            return String(s.prefix(textMax))
        }
        func id() -> String? {
            for k in ["id", "grant_id"] {
                if let s = text(k) { return s }
                if let n = g[k] as? NSNumber, CFGetTypeID(n) != CFBooleanGetTypeID() { return n.stringValue }
            }
            return nil
        }
        func int(_ k: String) -> Int? {
            guard let n = g[k] as? NSNumber, CFGetTypeID(n) != CFBooleanGetTypeID() else { return nil }
            let d = n.doubleValue
            return d.isFinite && d >= 0 && d < 1e6 ? Int(d) : nil
        }
        func bool(_ k: String) -> Bool? {
            guard let n = g[k] as? NSNumber, CFGetTypeID(n) == CFBooleanGetTypeID() else { return nil }
            return n.boolValue
        }
        let clears = ((g["clears"] as? [Any]) ?? []).compactMap { ($0 as? String)?.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }.prefix(clearsMax).map { String($0.prefix(textMax)) }
        return Grant(id: id(), label: text("label"), resetsLeft: int("resets_left"), kind: Grant.Kind(text("type")),
                     clears: Array(clears), endsAt: UsageParser.date(g["ends_at"]), usableNow: bool("usable_now"),
                     unavailableReason: text("unavailable_reason"))
    }

    // MARK: what they leave

    /// The grants that reset the week.
    public var weekGrants: [Grant] { grants.filter(\.isWeek) }
    /// The grants that reset the 5-hour session only.
    public var sessionGrants: [Grant] { grants.filter(\.isSession) }
    /// The others (a model's own limit, a kind not known), kept apart.
    public var otherGrants: [Grant] { grants.filter(\.isOther) }

    /// The week resets left now: the sum of `resetsLeft` over the week grants usable now (one that doesn't say counts 0).
    public var weekLeft: Int { weekGrants.filter(\.usable).reduce(0) { $0 + ($1.resetsLeft ?? 0) } }

    /// The week grant to claim now, of the usable ones that can be claimed (they have an id): the one that ends soonest
    /// (one that doesn't say ends last), then the one with the most left (one that doesn't say counts 0), then the
    /// reply's order. nil when none.
    public var weekToClaim: Grant? {
        let open = weekGrants.enumerated().filter { $0.element.usable && $0.element.id != nil }
        return open.min { a, b in
            let ea = a.element.endsAt ?? .distantFuture, eb = b.element.endsAt ?? .distantFuture
            if ea != eb { return ea < eb }
            let la = a.element.resetsLeft ?? 0, lb = b.element.resetsLeft ?? 0
            if la != lb { return la > lb }
            return a.offset < b.offset
        }?.element
    }

    /// A week grant the reply says can't be used now (`usable_now` false), with its reason and end; nil when none, or when
    /// another week grant is usable now.
    public var cooldown: Cooldown? {
        guard weekToClaim == nil, let g = weekGrants.first(where: { $0.usableNow == false }) else { return nil }
        return Cooldown(grant: g, reason: g.unavailableReason, until: g.endsAt)
    }
}

/// Claiming one reset: the request to send (the caller adds Authorization and its own User-Agent, and sends it) and the
/// answer read.
public enum LimitResetClaim {
    /// The usage reply's query that adds the grants.
    public static let usageQuery = "cedar_ember=1&skip_spend=1"
    /// The program the grants belong to.
    public static let program = "cedar_ember"
    /// The beta header the usage endpoint and the claim take.
    public static let betaHeader = "anthropic-beta", betaValue = "oauth-2025-04-20"
    /// The API's host.
    public static let host = "https://api.anthropic.com"

    /// One claim to send.
    public struct Request: Equatable {
        public var url: URL
        public var method: String
        /// Content-Type, Accept and the beta header; never Authorization or User-Agent (the caller's).
        public var headers: [String: String]
        public var body: Data
        /// The claim's own id (a fresh UUID each time, so a claim sent twice is told apart).
        public var requestID: String
    }

    /// The claim of `grant` in the organisation `organization` (its id): POST /api/organizations/<org>/reset_rate_limits
    /// with {"program":"cedar_ember","grant_id":…,"request_id":…}. nil when the organisation or the grant's id is missing,
    /// or the organisation id isn't a plain id (letters, digits and dashes only: it goes in the path).
    public static func request(organization: String, grant: LimitResets.Grant, requestID: UUID = UUID()) -> Request? {
        let org = organization.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !org.isEmpty, org.count <= 64, org.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-") }),
              let id = grant.id, let url = URL(string: host + "/api/organizations/\(org)/reset_rate_limits") else { return nil }
        let rid = requestID.uuidString.lowercased()
        let o: [String: Any] = ["program": program, "grant_id": id, "request_id": rid]
        guard let body = try? JSONSerialization.data(withJSONObject: o, options: [.sortedKeys]) else { return nil }
        return Request(url: url, method: "POST",
                       headers: ["Content-Type": "application/json", "Accept": "application/json", betaHeader: betaValue],
                       body: body, requestID: rid)
    }

    /// How a claim went.
    public enum Outcome: Equatable {
        /// It was taken.
        case ok
        /// It was refused, with the reason as the answer gave it (or the HTTP status when it gave none).
        case refused(String)
        /// Not known (no answer, or one that says neither).
        case unknown
    }

    /// The claim's answer: `status` (nil: no answer reached the app) and its body (any shape, at most
    /// `LimitResets.replyMax` read). 2xx is ok unless the body says it failed; 4xx and 5xx are refused with the reason the
    /// body gives (`error.message`, `error`, `message`, `detail`, `reason`), else "HTTP <status>".
    public static func answer(status: Int?, body: Data?) -> Outcome {
        let j = body.flatMap { $0.count <= LimitResets.replyMax ? (try? JSONSerialization.jsonObject(with: $0)) as? [String: Any] : nil }
        func text(_ v: Any?) -> String? {
            guard let s = (v as? String)?.trimmingCharacters(in: .whitespacesAndNewlines), !s.isEmpty else { return nil }
            return String(s.prefix(LimitResets.textMax))
        }
        let reason = text((j?["error"] as? [String: Any])?["message"]) ?? text(j?["error"]) ?? text(j?["message"])
            ?? text(j?["detail"]) ?? text(j?["reason"])
        let saidFailed = (j?["success"] as? Bool) == false || (j?["ok"] as? Bool) == false || j?["error"] != nil
        guard let status else { return .unknown }
        switch status {
        case 200..<300: return saidFailed ? .refused(reason ?? "HTTP \(status)") : .ok
        case 400..<600: return .refused(reason ?? "HTTP \(status)")
        default: return .unknown
        }
    }
}
