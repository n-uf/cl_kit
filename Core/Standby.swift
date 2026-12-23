// ProfileCore · standby accounts: one of a profile's other accounts, and the tidy standby list. Rules only: which one to
// pick, the notes and the words stay in each app.

import Foundation

/// One of a profile's other accounts.
public struct StandbyAccount: Codable, Equatable, Hashable, Identifiable, Sendable {
    public var id: String                 // short and fixed: an app may name what it keeps for the account by it
    public var email: String              // as found or typed; shown
    public var seat: Seat?                // the account and organisation, once a sign-in or the window's records said
    public var addedAt: Date?
    public var plan: String?              // Claude's own name for its plan ("Ultra"), as last seen in use
    public var lastInUse: Date?           // when it was last the profile's account in use (it left the folder then); nil: never here
    /// Its week as last read while it was in use, and when that week starts again: kept to pick which standby account a
    /// full limit offers (an app's own order), never shown. A standby account isn't read.
    public var lastWeek: Double?
    public var lastWeekResets: Date?

    public init(email: String, seat: Seat? = nil, addedAt: Date? = Date(), id: String = StandbyAccount.newID(),
                plan: String? = nil, lastInUse: Date? = nil, lastWeek: Double? = nil, lastWeekResets: Date? = nil) {
        self.id = id; self.email = email; self.seat = seat; self.addedAt = addedAt
        self.plan = plan; self.lastInUse = lastInUse; self.lastWeek = lastWeek; self.lastWeekResets = lastWeekResets
    }

    public static func newID() -> String { String(UUID().uuidString.lowercased().filter(\.isHexDigit).prefix(8)) }

    /// The entry as the one owner rule compares it (AccountIdentity.sameAccount): its seat, with the entry's address when
    /// the seat has none; else its address only.
    public var identity: AccountIdentity {
        var i = seat.map { AccountIdentity($0) } ?? AccountIdentity(account: nil, email: nil, organization: nil, source: .guessed)
        if (i.email ?? "").isEmpty { i.email = email }
        return i
    }

    /// The decoder's clock, when a caller gives one (`decoder.userInfo[StandbyAccount.now]`); else the Mac's.
    public static let now = CodingUserInfoKey(rawValue: "profilecore.now")!

    private enum CodingKeys: String, CodingKey { case id, email, seat, addedAt, plan, lastInUse, lastWeek, lastWeekResets }

    /// Read with every date and the week kept in a sane range (`sane`): a hand-edited or crafted value is
    /// dropped, never trusted (a date from far away would trap the words that say how long ago it was).
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        email = try c.decode(String.self, forKey: .email)
        seat = try c.decodeIfPresent(Seat.self, forKey: .seat)
        plan = try? c.decodeIfPresent(String.self, forKey: .plan)
        let now = decoder.userInfo[Self.now] as? Date ?? Date()
        addedAt = Self.sane((try? c.decodeIfPresent(Date.self, forKey: .addedAt)) ?? nil, now: now)
        lastInUse = Self.sane((try? c.decodeIfPresent(Date.self, forKey: .lastInUse)) ?? nil, now: now)
        lastWeekResets = Self.sane((try? c.decodeIfPresent(Date.self, forKey: .lastWeekResets)) ?? nil, now: now, ahead: 60 * 86400)
        lastWeek = ((try? c.decodeIfPresent(Double.self, forKey: .lastWeek)) ?? nil).flatMap { $0.isFinite && $0 >= 0 && $0 <= 1000 ? $0 : nil }
    }

    /// A date read from a saved record, or nil when it isn't one an app could have written: not a number, before 2000,
    /// or later than now plus `ahead` (a day, or a reset up to two months ahead).
    static func sane(_ d: Date?, now: Date, ahead: TimeInterval = 86400) -> Date? {
        guard let d, d.timeIntervalSinceReferenceDate.isFinite,
              d >= Date(timeIntervalSince1970: 946_684_800), d <= now.addingTimeInterval(ahead) else { return nil }
        return d
    }

    /// Known to be full: its week was full when it was last read, and that week hasn't started again yet.
    public func knownFull(now: Date = Date()) -> Bool {
        guard let w = lastWeek, LimitRules.isFull(w) else { return false }
        return (lastWeekResets ?? .distantFuture) > now
    }
}

/// The standby lists as they must be: within one profile, one entry per seat (account id and organisation; an entry
/// known only by its address, by that), never the profile's own account in use. A seat may stand by in several profiles,
/// and be one profile's account in use while it stands by in another: only the same seat twice inside one profile is
/// tidied. A personal plan and a Team seat on one account id are two seats. An entry whose organisation isn't known (nil
/// or "") is the seat not known yet: it joins the one seat the account has in that profile (or the one its record names,
/// when it has several there); with none to join it stays apart. An app tidies its lists when it reads its profiles
/// (`merge`), and says a list that changed in its own words.
public enum StandbyTidy {
    /// The one entry a seat has on a standby list: its account id and organisation in normal form ("<id>|<organisation>",
    /// "<id>|" when the organisation isn't known), else "@" and its address (any case). Two entries with one key are one
    /// seat here.
    public static func key(_ s: StandbyAccount) -> String {
        guard let seat = s.seat else { return "@" + s.email.lowercased() }
        return AccountID.normal(seat.account) + "|" + (org(seat) ?? "")
    }

    /// A seat's organisation in normal form, nil when it isn't known (nil or "").
    static func org(_ s: Seat?) -> String? { s?.organization.flatMap { $0.isEmpty ? nil : AccountID.normal($0) } }

    /// `list` with `incoming` entries joined to it, as the tidy keeps one profile's list: each seat once (the list's own
    /// entries first, in their order), never `inUse` (the profile's account in use). Every caller that adds standby
    /// entries to a profile (a profile's accounts moving to another) uses it, so the next tidy changes nothing; a whole
    /// list is tidied by merging nothing into it (`merge([], into: list, …)`). `recordOrgs`: the organisation each
    /// account's own record names (asked only when an entry whose organisation isn't known meets two or more seats of its
    /// account in one profile).
    public static func merge(_ incoming: [StandbyAccount], into list: [StandbyAccount], inUse: Seat?,
                             recordOrgs: () -> [String: String] = { [:] }) -> [StandbyAccount] {
        tidied(list + incoming, inUse: inUse, recordOrgs: recordOrgs)
    }

    /// One profile's standby list tidied: one entry per seat, never the account in use.
    static func tidied(_ standby: [StandbyAccount], inUse own: Seat?, recordOrgs: () -> [String: String]) -> [StandbyAccount] {
        var orgs: [String: String]?
        let ownAccount = own.map { AccountID.normal($0.account) }, ownOrg = org(own)
        // the seats each account has in this profile, by their known organisations (its standby entries' and its own)
        var seats: [String: Set<String>] = [:]
        for s in standby.map(\.seat) + [own] {
            if let s, let o = org(s) { seats[AccountID.normal(s.account), default: []].insert(o) }
        }
        // a seat's key in this profile: an organisation not known joins the account's one seat here, or its record's
        func key(_ seat: Seat) -> String {
            let a = AccountID.normal(seat.account)
            if let o = org(seat) { return a + "|" + o }
            let known = seats[a] ?? []
            if known.count == 1 { return a + "|" + known.first! }
            if known.count > 1 {
                if orgs == nil { orgs = recordOrgs() }
                if let r = orgs?[a].flatMap({ $0.isEmpty ? nil : AccountID.normal($0) }), known.contains(r) { return a + "|" + r }
            }
            return a + "|"
        }
        var kept: [StandbyAccount] = []
        var at: [String: Int] = [:]
        for s in standby {
            // the profile's own account in use: its seat; with its organisation not known, only the entries of its id whose
            // organisation isn't known either (it never takes a known seat of its id for its own)
            if let seat = s.seat, let a = ownAccount, AccountID.normal(seat.account) == a {
                if let o = ownOrg { if key(seat) == a + "|" + o { continue } }
                else if org(seat) == nil { continue }
            }
            let k = s.seat.map(key) ?? "@" + s.email.lowercased()
            guard let n = at[k] else { at[k] = kept.count; kept.append(s); continue }
            kept[n] = joined(kept[n], s)
        }
        return kept
    }

    /// Two entries of one seat as one. Alike (both with a known organisation, or both without): the newer one's seat,
    /// last use, week and plan. One not known joining a known one: the known entry's seat, plan and week stay (they are
    /// that seat's own), and only a newer last use is taken.
    static func joined(_ one: StandbyAccount, _ s: StandbyAccount) -> StandbyAccount {
        var out = one
        let newer = (s.lastInUse ?? .distantPast) > (one.lastInUse ?? .distantPast)
        switch (org(one.seat) != nil, org(s.seat) != nil) {
        case (true, false):
            if newer { out.lastInUse = s.lastInUse }
        case (false, true):
            // the known one's own values, in the place (and under the id) of the entry it joins
            out = s
            out.id = one.id
            if !newer { out.lastInUse = one.lastInUse ?? s.lastInUse }
            if out.addedAt == nil { out.addedAt = one.addedAt }
        default:
            if newer {
                out.seat = s.seat; out.lastInUse = s.lastInUse; out.lastWeek = s.lastWeek; out.lastWeekResets = s.lastWeekResets
                out.plan = s.plan ?? one.plan
            }
        }
        if out.email.isEmpty { out.email = one.email.isEmpty ? s.email : one.email }
        return out
    }
}
