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
        /// It can be used now: the reply says so (`usable_now` true) and says resets are left (`resets_left` above 0). One
        /// count rule everywhere: a count not said (or not a count) is 0.
        public var usable: Bool { usableNow == true && (resetsLeft ?? 0) > 0 }
        /// It can be claimed now: usable, and it has an id to name.
        public var claimable: Bool { usable && id != nil }
    }

    /// A cooldown, as the reply names it (`cooldown_until`): until when, and why (the reason a week grant that can't be
    /// used now gives, the soonest; nil when none does).
    public struct Cooldown: Equatable {
        public var until: Date
        public var reason: String?
        public init(until: Date, reason: String? = nil) { self.until = until; self.reason = reason }
    }

    /// The grants, in the reply's order (at most `grantsMax`).
    public var grants: [Grant]
    /// The account may have resets at all (`eligible`); nil: not said. False: nothing is shown (`shows`).
    public var eligible: Bool?
    /// Why not (`ineligible_reason`), as given.
    public var ineligibleReason: String?
    /// The account is at a limit now (`at_limit`); nil: not said.
    public var atLimit: Bool?
    /// Until when resets wait (`cooldown_until`); nil: no cooldown.
    public var cooldownUntil: Date?
    /// How many grants are used up (`exhausted`, the list's length); nil: not said.
    public var exhaustedCount: Int?
    /// The grant that comes next (`next_grant_id`).
    public var nextGrantID: String?
    /// When the week's resets renew (`weekly_resets_at`).
    public var weeklyResetsAt: Date?

    public init(grants: [Grant] = [], eligible: Bool? = nil, ineligibleReason: String? = nil, atLimit: Bool? = nil,
                cooldownUntil: Date? = nil, exhaustedCount: Int? = nil, nextGrantID: String? = nil, weeklyResetsAt: Date? = nil) {
        self.grants = grants; self.eligible = eligible; self.ineligibleReason = ineligibleReason; self.atLimit = atLimit
        self.cooldownUntil = cooldownUntil; self.exhaustedCount = exhaustedCount; self.nextGrantID = nextGrantID
        self.weeklyResetsAt = weeklyResetsAt
    }

    /// The largest reply read (bytes): a larger one is no answer. And the most grants, the longest id, label and reason
    /// (a longer id is none, never cut: it is sent back), and the clears kept per grant.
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
    /// The same from a reply already parsed (the usage reply's object): its `cedar_ember` object, or the reply itself
    /// when it has none. Entries that aren't objects are dropped before the cap, so they can't hide grants.
    public static func of(_ j: [String: Any]) -> LimitResets {
        let p = (j["cedar_ember"] as? [String: Any]) ?? j
        let list = p["grants"] as? [Any] ?? []
        return LimitResets(grants: Array(list.lazy.compactMap { $0 as? [String: Any] }.prefix(grantsMax)).map(grant),
                           eligible: flag(p["eligible"]), ineligibleReason: clean(p["ineligible_reason"]), atLimit: flag(p["at_limit"]),
                           cooldownUntil: date(p["cooldown_until"]), exhaustedCount: (p["exhausted"] as? [Any])?.count,
                           nextGrantID: grantID(p["next_grant_id"]), weeklyResetsAt: date(p["weekly_resets_at"]))
    }

    /// A date as the usage reply writes one (UsageParser's), never from a JSON true or false (that would be 1970).
    static func date(_ v: Any?) -> Date? { flag(v) == nil ? UsageParser.date(v) : nil }

    /// What is trimmed from every text's ends, the same set everywhere: white space, line ends and control characters.
    static let edges = CharacterSet.whitespacesAndNewlines.union(.controlCharacters)

    /// A text as kept: cut before the work (so a long one costs no more than a short one), runs of white space and
    /// control characters made one space, trimmed, at most `max` characters; nil when it isn't a text or nothing is left.
    static func clean(_ v: Any?, max: Int = textMax) -> String? {
        guard let s = v as? String else { return nil }
        var out = String.UnicodeScalarView()
        var gap = false
        for u in s.unicodeScalars.prefix(4 * max) {
            if edges.contains(u) { gap = !out.isEmpty; continue }
            if gap { out.append(" "); gap = false }
            out.append(u)
        }
        let t = String(String(out).prefix(max))
        return t.isEmpty ? nil : t
    }

    /// A JSON true or false (never a number standing for one).
    static func flag(_ v: Any?) -> Bool? {
        guard let n = v as? NSNumber, CFGetTypeID(n) == CFBooleanGetTypeID() else { return nil }
        return n.boolValue
    }

    /// A grant's id: a text (trimmed, at most `textMax`; a longer one is none, never cut) or a whole number from 0.
    static func grantID(_ v: Any?) -> String? {
        if let s = v as? String {
            guard s.utf8.count <= 4 * textMax else { return nil }
            let t = s.trimmingCharacters(in: edges)
            return t.isEmpty || t.count > textMax ? nil : t
        }
        guard let n = v as? NSNumber, CFGetTypeID(n) != CFBooleanGetTypeID() else { return nil }
        let d = n.doubleValue
        guard d.isFinite, d >= 0, d < 1e15, d == d.rounded() else { return nil }
        return String(n.int64Value)
    }

    static func grant(_ g: [String: Any]) -> Grant {
        func int(_ k: String) -> Int? {
            guard let n = g[k] as? NSNumber, CFGetTypeID(n) != CFBooleanGetTypeID() else { return nil }
            let d = n.doubleValue
            return d.isFinite && d >= 0 && d < 1e6 ? Int(d) : nil
        }
        let ends = date(g["ends_at"])
        let clears = ((g["clears"] as? [Any]) ?? []).lazy.compactMap { $0 as? String }.prefix(clearsMax)
            .compactMap { clean($0)?.lowercased() }
        return Grant(id: grantID(g["id"]) ?? grantID(g["grant_id"]), label: clean(g["label"]), resetsLeft: int("resets_left"),
                     kind: Grant.Kind(clean(g["type"])), clears: Array(clears), endsAt: ends, usableNow: flag(g["usable_now"]),
                     unavailableReason: clean(g["unavailable_reason"]))
    }

    // MARK: what they leave

    /// The grants that reset the week.
    public var weekGrants: [Grant] { grants.filter(\.isWeek) }
    /// The grants that reset the 5-hour session only.
    public var sessionGrants: [Grant] { grants.filter(\.isSession) }
    /// The others (a model's own limit, a kind not known), kept apart.
    public var otherGrants: [Grant] { grants.filter(\.isOther) }

    /// Resets are shown at all: unless the reply says the account isn't eligible (`eligible` false). When it says so,
    /// nothing is left, to claim or waiting.
    public var shows: Bool { eligible != false }

    /// The week resets that can be claimed now: the sum of `resetsLeft` over the claimable week grants (`claimable`:
    /// usable, with an id), so it never counts a reset no claim can name. 0 when not eligible.
    public var weekLeft: Int { shows ? weekGrants.filter(\.claimable).reduce(0) { $0 + ($1.resetsLeft ?? 0) } : 0 }

    /// The week grant to claim now, of the claimable ones, in `soonest` order. nil when none, or not eligible.
    public var weekToClaim: Grant? { shows ? LimitResets.soonest(weekGrants.filter(\.claimable)) : nil }

    /// The cooldown the reply names (`cooldown_until`; never a grant's own end), with the reason of the soonest week grant
    /// that can't be used now (`usable_now` false), if one gives it. nil when none is named, or not eligible. A date, not a
    /// verdict: the caller compares it with its clock. A grant whose `usable_now` isn't said is neither claimable nor
    /// waiting.
    public var cooldown: Cooldown? {
        guard shows, let until = cooldownUntil else { return nil }
        let waiting = LimitResets.soonest(weekGrants.filter { $0.usableNow == false && $0.unavailableReason != nil })
        return Cooldown(until: until, reason: waiting?.unavailableReason)
    }

    /// The one order of grants: the one that ends soonest (one that doesn't say ends last), then the one with the most
    /// left, then the reply's order.
    static func soonest(_ grants: [Grant]) -> Grant? {
        grants.enumerated().min { a, b in
            let ea = a.element.endsAt ?? .distantFuture, eb = b.element.endsAt ?? .distantFuture
            if ea != eb { return ea < eb }
            let la = a.element.resetsLeft ?? 0, lb = b.element.resetsLeft ?? 0
            if la != lb { return la > lb }
            return a.offset < b.offset
        }?.element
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
        /// The claim's own id (a fresh UUID for each claim built, so two claims are told apart). An answer that is
        /// `unknown` is retried with this same request, never a new one.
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
        /// It was refused and nothing was spent, with the reason as the answer gave it (white space made one space, at
        /// most `LimitResets.textMax`), or "HTTP <status>" for a 4xx that gave none.
        case refused(String)
        /// Not known whether it was taken: no answer, a timeout (408) or a server error (5xx), a 2xx whose body can't be
        /// read, or one that says it failed without a reason. The caller may send the SAME `Request` again (its
        /// `requestID` unchanged), never a new one: a new request_id can spend a second reset.
        case unknown
    }

    /// The claim's answer: `status` (nil: no answer reached the app) and its body (any shape, at most
    /// `LimitResets.replyMax` read).
    /// - 2xx with no body (or only white space), or 204: ok. With a body: ok when it is a JSON object that doesn't say it
    ///   failed (`success` or `ok` false, or an `error` that is a text, true, or an object with a message or a type; a
    ///   null error is none); refused when it says so with a reason; unknown when it says so without one, or the body
    ///   isn't a JSON object (a sign-in page in between, say) or is larger than the cap.
    /// - 408 and 5xx: unknown (the server may have taken it).
    /// - Any other 4xx: refused, with the body's reason (`error.message`, `error`, `message`, `detail`, `reason`), else
    ///   "HTTP <status>".
    /// - Anything else: unknown.
    public static func answer(status: Int?, body: Data?) -> Outcome {
        guard let status else { return .unknown }
        let data = body ?? Data()
        let j = data.count <= LimitResets.replyMax ? (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] : nil
        let clean = { LimitResets.clean($0) }
        let error = j?["error"]
        let reason = clean((error as? [String: Any])?["message"]) ?? clean(error) ?? clean(j?["message"])
            ?? clean(j?["detail"]) ?? clean(j?["reason"])
        let errorSaid: Bool
        switch error {
        case let s as String: errorSaid = clean(s) != nil
        case let o as [String: Any]: errorSaid = clean(o["message"]) != nil || clean(o["type"]) != nil
        default: errorSaid = LimitResets.flag(error) == true
        }
        let saidFailed = LimitResets.flag(j?["success"]) == false || LimitResets.flag(j?["ok"]) == false || errorSaid
        switch status {
        case 200..<300:
            if status == 204 || data.allSatisfy({ $0 == 0x20 || $0 == 0x09 || $0 == 0x0A || $0 == 0x0D }) { return .ok }
            guard j != nil else { return .unknown }
            return saidFailed ? reason.map(Outcome.refused) ?? .unknown : .ok
        case 408, 500..<600: return .unknown
        case 400..<500: return .refused(reason ?? "HTTP \(status)")
        default: return .unknown
        }
    }
}
