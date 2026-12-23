// Core checks for ProfileCore (Core/): compiled against the library ONLY, with Foundation and nothing of the app (no
// AppKit, SwiftUI or WidgetKit), which proves the rules need neither. The ids, the one comparison and identities without
// an id, the standby accounts read safely and the tidy standby list, fresh and full (in both modes), times in words with
// a fixed calendar, the colour level, and credits; then a lint that Core/ stays shareable; then the headline (whose
// numbers a headline shows: the split, a stale or mislabelled reading, signed out, unconfirmed, by age with both apps'
// thresholds); the display; and the saved shapes. Fake data only: example.com addresses, zero-pattern ids, made-up
// tokens.
//
// Runs with HOME at Checks/.work/core/home (Checks/run.sh sets and guards it); it reads only Core/'s own sources.

import Foundation
@testable import ProfileCore

setbuf(stdout, nil)
guard NSHomeDirectory().hasSuffix("/Checks/.work/core/home") else { print("refusing: HOME is \(NSHomeDirectory())"); exit(2) }
var passed = 0, failed = 0
func check(_ ok: Bool, _ what: String, line: Int = #line) {
    if ok { passed += 1 } else { failed += 1; print("FAIL (line \(line)): \(what)") }
}
func uuid(_ n: Int) -> String { "00000000-0000-4000-8000-" + String(format: "%012d", n) }
let t0 = Date(timeIntervalSince1970: 1_800_000_000)
var gmt = Calendar(identifier: .gregorian); gmt.timeZone = TimeZone(identifier: "GMT")!

// ============ 1. identity: the seat comparisons ============
do {
    let a = Seat(account: uuid(1), organization: uuid(51), email: "ann@example.com")
    check(a.same(Seat(account: uuid(1), organization: uuid(51), email: "other@example.com")), "the same seat: the ids, not the address")
    let hex = Seat(account: "00000000-0000-4000-8000-0000000000ab", organization: uuid(51))      // (uuid(n) has no letters to change case)
    check(!hex.same(Seat(account: hex.account.uppercased(), organization: uuid(51))) && hex.same(Seat(account: hex.account, organization: uuid(51))),
          "Seat.same is exact: another case is another seat (as before)")
    check(!a.same(Seat(account: uuid(1), organization: uuid(52))), "another organisation: another seat")
    check(!a.same(nil) && !a.same(Seat(account: uuid(2), organization: uuid(51))), "nil or another account: not the same")
    let noOrg = Seat(account: uuid(3))
    check(!noOrg.same(Seat(account: uuid(3), organization: "")) && noOrg.same(Seat(account: uuid(3))),
          "Seat.same: no organisation (nil) isn't an empty one (as before)")
    let id = SeatID(a)
    check(id.same(a) && !SeatID(hex).same(Seat(account: hex.account.uppercased(), organization: uuid(51))) && SeatID(noOrg).organization == ""
          && SeatID(noOrg).same(noOrg) && SeatID(noOrg).same(Seat(account: uuid(3), organization: "")),
          "SeatID.same: exact ids, no organisation is \"\" (as before)")
    check(SeatID(hex).sameIgnoringCase(Seat(account: hex.account.uppercased(), organization: uuid(51))) && !id.sameIgnoringCase(Seat(account: uuid(1), organization: uuid(52)))
          && SeatID(hex).sameIgnoringCase(SeatID(account: hex.account.uppercased(), organization: uuid(51))),
          "SeatID.sameIgnoringCase: a switch reaching its account, whatever the case (as before)")
    check(AccountID.same("ABC", "abc") && !AccountID.same(nil, "abc") && AccountID.normal("AbC") == "abc"
          && AccountID.sameOrganization(nil, "") && !AccountID.sameOrganization(nil, "x"), "AccountID: the loose comparison")
    // identity: by the ids when both have one, else by address and organisation (a running process says no id)
    let fromFile = AccountIdentity(a)
    let fromProcess = AccountIdentity(account: nil, email: "ANN@example.com", organization: uuid(51), source: .verified)
    check(fromFile.source == .guessed && fromProcess.matches(fromFile) && fromFile.matches(fromProcess), "no id on one side: the address and organisation")
    check(!AccountIdentity(account: nil, email: "ann@example.com", organization: uuid(52), source: .verified).matches(fromFile), "another organisation: another account")
    check(!AccountIdentity(account: uuid(9), email: "ann@example.com", organization: uuid(51), source: .guessed).matches(fromFile),
          "both with ids: the ids decide, not the address")
    // the one owner rule (sameAccount): matches, with one side known by its address only matched by the address
    let typed = AccountIdentity.address("ANN@example.com")
    check(typed.addressOnly && !fromFile.addressOnly && !fromProcess.addressOnly && typed.sameAccount(fromFile) && fromFile.sameAccount(typed),
          "an address only (no id, no organisation): the address decides, any case, either side")
    check(!AccountIdentity.address("").sameAccount(.address("")) && !AccountIdentity.address(nil).sameAccount(fromFile), "no address: never the same")
    check(AccountIdentity(hex).sameAccount(AccountIdentity(Seat(account: hex.account.uppercased(), organization: uuid(51).uppercased()))),
          "ids differing only by case: one account")
    check(!AccountIdentity(a).sameAccount(AccountIdentity(Seat(account: uuid(1), organization: uuid(52), email: a.email))),
          "the same address in another organisation (both ids): another account")
    check(noOrg.sameAccount(Seat(account: uuid(3), organization: "")) && !noOrg.same(Seat(account: uuid(3), organization: "")),
          "no organisation (nil) and an empty one: one account by the owner rule (Seat.same stays exact)")
    check(!a.sameAccount(Seat(account: uuid(9), organization: uuid(51), email: a.email)) && !a.sameAccount(nil),
          "both ids present but different: another account, never the address")
    check(!fromProcess.sameAccount(AccountIdentity(account: nil, email: "ann@example.com", organization: uuid(52), source: .guessed)),
          "an address with an organisation isn't address-only: the organisation counts")
    check(AccountIdentity(Seat(account: "", email: "ann@example.com")).addressOnly, "an empty id is none")
    let byAddress = StandbyAccount(email: "Ann@example.com", id: "q1"), seated = StandbyAccount(email: "", seat: Seat(account: uuid(1), organization: uuid(51)), id: "q2")
    check(byAddress.identity.addressOnly && AccountIdentity(a).sameAccount(byAddress.identity) && seated.identity.sameAccount(AccountIdentity(a))
          && seated.identity.email == "" && StandbyAccount(email: "x@example.com", seat: Seat(account: uuid(1)), id: "q3").identity.email == "x@example.com",
          "a standby entry's identity: its seat (the entry's address when the seat has none), else its address only")
    check(AccountIdentity(a).withoutOrganization.sameAccount(AccountIdentity(account: uuid(1).uppercased(), email: nil, organization: nil, source: .verified))
          && !AccountIdentity(a).sameAccount(AccountIdentity(account: uuid(1), email: nil, organization: nil, source: .verified)),
          "an id named without an organisation: compared with the seat's left out (withoutOrganization)")
    // the one seat comparison: the account, then the organisation by its id, else its name (any case); one-sided: not known
    func who(_ id: Int?, _ email: String?, org: Int? = nil, name: String? = nil) -> AccountIdentity {
        AccountIdentity(account: id.map(uuid), email: email, organization: org.map(uuid), organizationName: name, source: .guessed)
    }
    check(who(1, nil, org: 51).compare(who(1, nil, org: 51)) == .seat && who(1, nil, org: 51).compare(who(1, nil, org: 52)) == .different
          && who(1, nil).compare(who(1, nil)) == .seat && who(1, nil, org: 51).compare(who(1, nil)) == .seatNotKnown,
          "compare by ids: the organisation's id; none on both sides is one; one side only: seat not known")
    check(who(nil, "wu@example.com", name: "Example Team").compare(who(nil, "WU@example.com", name: "EXAMPLE TEAM")) == .seat
          && who(nil, "wu@example.com", name: "Example Team").compare(who(nil, "wu@example.com", name: "Wu Personal")) == .different
          && who(nil, "wu@example.com", name: "Example Team").compare(who(1, "wu@example.com", org: 52)) == .seatNotKnown,
          "compare by address: the organisation's name in any case; an id on one side and a name on the other can't be compared")
    check(who(1, "wu@example.com", org: 52, name: "Old Name").compare(who(1, nil, org: 52, name: "New Name")) == .seat
          && who(1, nil, org: 51, name: "Example Team").compare(who(1, nil, org: 52, name: "Example Team")) == .different,
          "both organisations' ids: they decide, not the names")
    check(who(1, "wu@example.com").compare(who(2, "wu@example.com")) == .different
          && who(nil, "wu@example.com").compare(who(nil, "zedekiah@example.com")) == .different && who(nil, nil).compare(who(nil, nil)) == .different,
          "another id (never the address then), another address, or nobody: different")
    check(!who(1, nil, org: 51).matches(who(1, nil)) && who(1, nil, org: 51).matches(who(1, nil, org: 51)),
          "matches is the same seat (a seat not known isn't)")
    // the saved shapes stay as they were (older Dock icon copies read the same files)
    let keys = (try? JSONSerialization.jsonObject(with: JSONEncoder().encode(Seat(account: "a", organization: "o", email: "e@example.com"))) as? [String: Any])?.keys.sorted()
    check(keys == ["account", "email", "organization"], "Seat's JSON keys: \(keys ?? [])")
    let idKeys = (try? JSONSerialization.jsonObject(with: JSONEncoder().encode(id)) as? [String: Any])?.keys.sorted()
    check(idKeys == ["account", "organization"], "SeatID's JSON keys: \(idKeys ?? [])")
}

// ============ 2. standby accounts: known full, read safely, tidy lists ============
do {
    let now = t0
    func sb(_ n: Int, seat: Bool = true, week: Double? = nil, resets: Date? = nil, used: TimeInterval? = nil) -> StandbyAccount {
        StandbyAccount(email: "s\(n)@example.com", seat: seat ? Seat(account: uuid(10 + n), organization: uuid(60 + n)) : nil,
                       addedAt: now, id: "k\(n)", lastInUse: used.map { now.addingTimeInterval(-$0) }, lastWeek: week, lastWeekResets: resets)
    }
    let full = sb(1, week: 100, resets: now.addingTimeInterval(3600))
    let light = sb(2, week: 10)
    let heavy = sb(3, week: 70)
    let reset = sb(6, week: 100, resets: now.addingTimeInterval(-60))
    check(full.knownFull(now: now) && !reset.knownFull(now: now) && !light.knownFull(now: now) && !sb(4).knownFull(now: now),
          "known full: a full week not started again; one that started again, a light one or one never read isn't")
    // read with the decoder's clock: dates from the future or before 2000 are dropped, the week kept sane
    let json = #"{"id":"k9","email":"s9@example.com","addedAt":\#(now.addingTimeInterval(5 * 86400).timeIntervalSinceReferenceDate),"lastInUse":-1e12,"lastWeek":5000}"#
    let dec = JSONDecoder(); dec.userInfo[StandbyAccount.now] = now
    let read = try? dec.decode(StandbyAccount.self, from: Data(json.utf8))
    check(read?.id == "k9" && read?.addedAt == nil && read?.lastInUse == nil && read?.lastWeek == nil, "a crafted standby entry: its dates and week dropped")
    let keys = (try? JSONSerialization.jsonObject(with: JSONEncoder().encode(light)) as? [String: Any])?.keys.sorted()
    check(keys == ["addedAt", "email", "id", "lastWeek", "seat"], "StandbyAccount's JSON keys stay its own: \(keys ?? [])")
    // the tidy list (merging nothing into a list): within one profile, one entry per seat, never the profile's own
    // account in use
    var dup = light; dup.id = "kd"; dup.seat?.account = uuid(12).uppercased(); dup.lastInUse = now
    let inUseElsewhere = sb(7)
    var ownInUse = sb(11); ownInUse.seat = Seat(account: uuid(1).uppercased(), organization: uuid(51))
    let tidy = StandbyTidy.merge([], into: [light, dup, inUseElsewhere, ownInUse], inUse: Seat(account: uuid(1), organization: uuid(51)))
    check(tidy.map(\.id) == ["k2", "k7"] && tidy[0].lastInUse == now,
          "tidied: one seat twice (any case) is one entry with the newest last use, the profile's own account in use goes")
    check(tidy.contains { $0.id == "k7" },
          "a seat in use in another profile stands by here: a seat may belong to several profiles, only twice in one is tidied")
    check(StandbyTidy.merge([], into: [light, heavy], inUse: nil) == [light, heavy], "a tidy list stays as it is")
    func merged(_ a: StandbyAccount, _ b: StandbyAccount, own: Seat? = nil, orgs: [String: String] = [:]) -> [StandbyAccount] {
        StandbyTidy.merge([], into: [a, b], inUse: own, recordOrgs: { orgs })
    }
    func entry(_ id: String, org: String?, used: TimeInterval) -> StandbyAccount {
        StandbyAccount(email: "m@example.com", seat: Seat(account: uuid(40), organization: org, email: "m@example.com"), id: id,
                       lastInUse: now.addingTimeInterval(-used))
    }
    // a personal plan and a Team seat on one account id: two seats, both stay
    let withOrgOld = entry("a", org: uuid(41), used: 600), noOrgNew = entry("b", org: nil, used: 60), emptyOrgNew = entry("c", org: "", used: 60)
    let otherOrg = entry("d", org: uuid(42), used: 60)
    check(merged(withOrgOld, otherOrg).map(\.id) == ["a", "d"], "one account id in two organisations: two seats, both kept")
    check(merged(withOrgOld, otherOrg, own: Seat(account: uuid(40), organization: uuid(42))).map(\.id) == ["a"],
          "the other seat of the account in use stands by; the seat in use itself doesn't")
    // an entry whose organisation isn't known joins the account's one seat here, never swapping the known one for none
    check(merged(withOrgOld, noOrgNew).map(\.seat?.organization) == [uuid(41)] && merged(withOrgOld, emptyOrgNew).map(\.seat?.organization) == [uuid(41)]
          && merged(noOrgNew, withOrgOld).map(\.seat?.organization) == [uuid(41)] && merged(noOrgNew, withOrgOld).first?.lastInUse == noOrgNew.lastInUse,
          "a seat not known joins the one known seat (nil or \"\"), keeping the known organisation and the newest last use")
    let three = StandbyTidy.merge([], into: [withOrgOld, otherOrg, noOrgNew], inUse: nil)
    check(three.map(\.id) == ["a", "d", "b"], "with two seats and no record to say which, a seat not known stays apart")
    let hinted = StandbyTidy.merge([], into: [withOrgOld, otherOrg, noOrgNew], inUse: nil,
                                   recordOrgs: { [uuid(40): uuid(42).uppercased()] })
    check(hinted.map(\.id) == ["a", "d"] && hinted[1].lastInUse == noOrgNew.lastInUse, "...and joins the seat its record names")
    check(merged(noOrgNew, emptyOrgNew).count == 1 && merged(noOrgNew, otherOrg, own: Seat(account: uuid(40))).map(\.id) == ["d"],
          "two not known are one; the account in use with no organisation drops only its id's entries not known either, never a known seat")
    check(merged(otherOrg, noOrgNew, own: Seat(account: uuid(40), organization: "")).map(\.id) == ["d"],
          "...the same with an empty organisation; a known seat of its id (the Team seat) stands by")
    // one not known joining a known one: the known seat's own plan and week stay, only a newer last use is taken
    var known = entry("k", org: uuid(41), used: 600); known.plan = "Team"; known.lastWeek = 40; known.lastWeekResets = now
    var unknownNewer = entry("u", org: nil, used: 60); unknownNewer.plan = "Max"; unknownNewer.lastWeek = 90; unknownNewer.lastWeekResets = nil
    for pair in [(known, unknownNewer), (unknownNewer, known)] {
        let one = merged(pair.0, pair.1)
        check(one.count == 1 && one[0].seat?.organization == uuid(41) && one[0].plan == "Team" && one[0].lastWeek == 40
              && one[0].lastWeekResets == now && one[0].lastInUse == unknownNewer.lastInUse && one[0].id == pair.0.id,
              "a seat not known joining the known one (\(pair.0.id) first): the known plan and week, the newest last use, the first entry's id")
    }
    // merge(into:): entries joining a profile's list, as the tidy keeps it
    let into = StandbyTidy.merge([noOrgNew, otherOrg, withOrgOld, sb(5, seat: false)], into: [withOrgOld],
                                 inUse: Seat(account: uuid(40), organization: uuid(42)))
    check(into.map(\.id) == ["a", "b", "k5"],
          "merge: the list's entries first, each seat once, never the account in use; a seat not known with two seats here stays apart (\(into.map(\.id)))")
    check(StandbyTidy.merge([], into: into, inUse: Seat(account: uuid(40), organization: uuid(42))) == into,
          "...so the next tidy changes nothing")
    check(StandbyTidy.key(withOrgOld) == uuid(40) + "|" + uuid(41) && StandbyTidy.key(noOrgNew) == uuid(40) + "|"
          && StandbyTidy.key(emptyOrgNew) == StandbyTidy.key(noOrgNew) && StandbyTidy.key(sb(5, seat: false)) == "@s5@example.com",
          "the key: account id and organisation, else the address")
}

// ============ 3. limits: fresh, full, the blocker, the countdown face ============
do {
    let now = t0
    check(Freshness.isFresh(now.addingTimeInterval(-60), now: now) && !Freshness.isFresh(now.addingTimeInterval(-16 * 60), now: now)
          && !Freshness.isFresh(now.addingTimeInterval(120), now: now) && !Freshness.isFresh(nil, now: now), "fresh: the last 15 minutes, a minute ahead at most")
    check(Freshness.passed(now, now: now) && !Freshness.passed(now.addingTimeInterval(1), now: now) && !Freshness.passed(nil, now: now), "a reset that has passed")
    check(AtLimit.isFull(99.5) && !AtLimit.isFull(99.4) && !AtLimit.isFull(nil), "full: 100 as the cards round it")
    check(AtLimit.holding(100, nil, now: now) && !AtLimit.holding(100, now, now: now), "holding: full and not reset (an unknown reset holds)")
    let later = now.addingTimeInterval(7200), sooner = now.addingTimeInterval(600)
    check(AtLimit.blocker(fiveHour: 100, fiveHourResets: sooner, weekly: 100, weeklyResets: later, now: now) == FullLimit(kind: .week, resets: later, alsoFull: .fiveHour),
          "both full: the one that resets last holds it back")
    check(AtLimit.blocker(fiveHour: 100, fiveHourResets: later, weekly: 100, weeklyResets: later, now: now)?.kind == .week, "a tie: the week")
    check(AtLimit.blocker(fiveHour: 100, fiveHourResets: nil, weekly: 100, weeklyResets: later, now: now) == FullLimit(kind: .fiveHour, resets: nil, alsoFull: .week),
          "an unknown reset counts as last")
    check(AtLimit.blocker(fiveHour: 40, fiveHourResets: nil, weekly: 99, weeklyResets: nil, now: now) == nil, "nothing full: no blocker")
    check(FullLimit(kind: .fiveHour, resets: now.addingTimeInterval(102 * 60)).minutesLeft(now) == 102 && FullLimit(kind: .week, resets: nil).minutesLeft(now) == nil,
          "the full limit's minutes left (the words are each app's)")
    // full in two modes: acts (fresh numbers only) and display (dated, the reset still ahead, however old)
    let ahead = now.addingTimeInterval(3600)
    check(AtLimit.full(100, resets: ahead, readAt: now.addingTimeInterval(-120), mode: .acts(freshFor: 300), now: now)
          && !AtLimit.full(100, resets: ahead, readAt: now.addingTimeInterval(-600), mode: .acts(freshFor: 300), now: now)
          && AtLimit.full(100, resets: nil, readAt: now, mode: .acts(freshFor: 300), now: now), "acts: only fresh numbers (the threshold the caller's)")
    check(AtLimit.full(100, resets: ahead, readAt: now.addingTimeInterval(-86400), mode: .display, now: now)
          && !AtLimit.full(100, resets: nil, readAt: now, mode: .display, now: now)
          && !AtLimit.full(100, resets: now.addingTimeInterval(-1), readAt: now, mode: .display, now: now)
          && !AtLimit.full(90, resets: ahead, readAt: now, mode: .display, now: now), "display: dated and still ahead; a dateless 100% doesn't count")
    check(Freshness.isFresh(now.addingTimeInterval(-200), now: now, within: 300) && !Freshness.isFresh(now.addingTimeInterval(-400), now: now, within: 300),
          "freshness: the window is the caller's")
    let u = Usage(fiveHour: 30, fiveHourResets: now.addingTimeInterval(-1), weekly: 60, weeklyResets: now.addingTimeInterval(86400), fetchedAt: now,
                  source: "Anthropic", scoped: [ScopedLimit(name: "Fable", percent: 40, resets: now.addingTimeInterval(-5))]).current(now: now)
    check(u.fiveHour == nil && u.weekly == 60 && u.scoped.first?.percent == nil && u.scoped.first?.key == "mfable", "a passed reset's percent goes")
    let c = Credits(enabled: true, used: 4.2, cap: 50, currency: "USD", out: false)
    check(c.inUse(fiveHour: 100, weekly: 10, now: now) && !c.inUse(fiveHour: 10, weekly: 10, now: now) && c.money(4.2) == "$4.20",
          "credits: in use at a full limit, the amount")
    check(Credits.carry(Credits(enabled: true, used: 5, cap: nil, currency: nil, out: false), from: c, now: now)?.spentAt == now, "credits: an amount that went up")
}

// ============ 3b. what holds a profile back (a full limit, or a standing refusal), and the week-only rule ============
do {
    let now = t0, later = t0.addingTimeInterval(3600), past = t0.addingTimeInterval(-60)
    func held(_ five: Double?, _ week: Double?, refusal: Refusal? = nil, fiveResets: Date? = later, weekResets: Date? = later) -> HeldBack? {
        AtLimit.heldBack(fiveHour: five, fiveHourResets: fiveResets, weekly: week, weeklyResets: weekResets, refusal: refusal, now: now)
    }
    let standing = Refusal(until: later, at: past, on: .unknown)
    check(held(100, 40) == HeldBack(window: .fiveHour, resets: later, refused: false) && held(100, 40)?.full == FullLimit(kind: .fiveHour, resets: later)
          && held(100, 100, weekResets: now.addingTimeInterval(7200))?.window == .week && held(100, 100, weekResets: now.addingTimeInterval(7200))?.alsoFull == .fiveHour,
          "a full limit holds it back (AtLimit.blocker: the one that resets last)")
    check(held(30, 53, refusal: standing) == HeldBack(window: .any, resets: later, refused: true) && held(30, 53, refusal: standing)?.full == nil,
          "a standing refusal with both numbers below 100: held back, the window not known (any)")
    check(held(30, nil, refusal: standing)?.window == .week && held(nil, 53, refusal: standing)?.window == .fiveHour,
          "the refusal's window is the one the numbers leave")
    check(held(nil, nil, refusal: Refusal(until: later, at: past, on: .fiveHour))?.window == .fiveHour
          && held(nil, nil, refusal: Refusal(until: later, at: past, on: .week))?.window == .week
          && held(nil, nil, refusal: standing)?.window == .any, "neither number known: the window the refusal named, else any")
    check(held(30, 53, refusal: Refusal(until: later, at: past, on: .week))?.window == .any
          && held(30, 53, refusal: Refusal(until: later, at: past, on: .fiveHour))?.window == .any,
          "both known (both below 100): any, whatever the refusal named (a 53% week is never marked full)")
    check(HeldBack(window: .week, resets: later, refused: true).full == nil && HeldBack(window: .any, resets: later, refused: true).full == nil
          && HeldBack(window: .any, resets: later, refused: false).full == nil, "HeldBack.full: none while a refusal holds it, nor for any")
    check(held(30, 53, refusal: Refusal(until: past, at: past, on: .unknown)) == nil && held(30, 53) == nil
          && held(30, 53, refusal: Refusal(until: nil, at: past, on: .unknown))?.refused == true,
          "a refusal past its end holds nothing back; one with no end stands until the caller lifts it")
    check(held(40, 53, refusal: standing, fiveResets: past)?.window == .fiveHour, "a number past its reset counts as not known")
    // the week-only rule, in its exact form
    check(Usage.hasFiveHour(fiveHour: nil, week: nil, refusedOn: nil, heldBack: nil), "nothing reported yet: the 5-hour row shows")
    check(!Usage.hasFiveHour(fiveHour: nil, week: 40, refusedOn: nil, heldBack: nil), "a week and never a 5-hour number: hidden")
    check(Usage.hasFiveHour(fiveHour: nil, week: 40, refusedOn: .fiveHour, heldBack: nil)
          && !Usage.hasFiveHour(fiveHour: nil, week: 40, refusedOn: .unknown, heldBack: nil),
          "...shown when a refusal names the 5-hour window (not one that names none)")
    check(Usage.hasFiveHour(fiveHour: nil, week: 40, refusedOn: nil, heldBack: HeldBack(window: .fiveHour, resets: nil, refused: true))
          && !Usage.hasFiveHour(fiveHour: nil, week: 100, refusedOn: nil, heldBack: HeldBack(window: .week, resets: later, refused: false)),
          "...shown when the 5-hour window holds it back; a full week alone keeps it hidden")
    let idle = Usage(fiveHour: 12, fiveHourResets: past, weekly: 40, weeklyResets: later, fetchedAt: past, source: "test")
    check(idle.hasFiveHour(now: now) && idle.current(now: now).fiveHour == nil,
          "an old 5-hour number (its reset passed: an idle 5-hour account) is never dropped: the row stays")
    check(!Usage(weekly: 40, weeklyResets: later, fetchedAt: past, source: "test").hasFiveHour(now: now)
          && Usage(weekly: 40, weeklyResets: later, fetchedAt: past, source: "test").hasFiveHour(refusal: Refusal(until: later, at: past, on: .unknown), now: now),
          "from the numbers: week-only hides it; a standing refusal the numbers leave to the 5-hour window shows it")
    var noWindow = idle; noWindow.noFiveHour = true
    check(!noWindow.hasFiveHour(now: now) && !noWindow.hasFiveHour(refusal: Refusal(until: later, at: past, on: .fiveHour), now: now),
          "a plan without the 5-hour window (noFiveHour) never shows it")
}

// ============ 4. times in words (a fixed calendar), and the level ============
do {
    let now = gmt.date(from: DateComponents(year: 2026, month: 11, day: 13, hour: 10, minute: 0))!
    let today = now.addingTimeInterval(5 * 3600 + 28 * 60)
    check(TimeWords.when(today, now: now, calendar: gmt) == "15:28" && TimeWords.back(today, now: now, calendar: gmt) == "back at 15:28", "today: the time")
    let sunday = gmt.date(from: DateComponents(year: 2026, month: 11, day: 15, hour: 13, minute: 0))!
    check(TimeWords.when(sunday, now: now, calendar: gmt) == "Sun 13:00" && TimeWords.back(sunday, now: now, calendar: gmt) == "back Sun 13:00", "within six days: the weekday")
    let nextMonth = gmt.date(from: DateComponents(year: 2026, month: 12, day: 24, hour: 9))!
    check(TimeWords.when(nextMonth, now: now, calendar: gmt) == "24 Dec", "further this year: the date")
    check(TimeWords.when(gmt.date(from: DateComponents(year: 2027, month: 1, day: 12))!, now: now, calendar: gmt) == "12 Jan 2027", "another year")
    // another system calendar: the words stay Gregorian (en_US_POSIX gave Gregorian before); only the time zone is the caller's
    for id in [Calendar.Identifier.buddhist, .japanese, .islamicUmmAlQura] {
        var other = Calendar(identifier: id); other.timeZone = TimeZone(identifier: "GMT")!
        let next = gmt.date(from: DateComponents(year: 2027, month: 1, day: 12))!
        // (whether the year is written follows the caller's calendar, as before: `now` (13 Nov 2026) and 12 Jan 2027 are both 1448 in the
        // Hijri one, so only that calendar writes "12 Jan"; the Buddhist and Japanese years turn on 1 Jan, so they write "12 Jan 2027")
        let words = TimeWords.when(next, now: now, calendar: other)
        check(words == (id == .islamicUmmAlQura ? "12 Jan" : "12 Jan 2027") && TimeWords.when(nextMonth, now: now, calendar: other) == "24 Dec"
              && TimeWords.when(today, now: now, calendar: other) == "15:28", "a \(id) calendar: Gregorian words (\(words))")
    }
    var tokyo = gmt; tokyo.timeZone = TimeZone(identifier: "Asia/Tokyo")!
    check(TimeWords.when(today, now: now, calendar: tokyo) == "Sat 00:28", "the time zone is the caller's: \(TimeWords.when(today, now: now, calendar: tokyo))")
    check(TimeWords.countdown(now.addingTimeInterval(30), now: now) == "1m" && TimeWords.countdown(now.addingTimeInterval(102 * 60), now: now) == "1h 42m"
          && TimeWords.countdown(now.addingTimeInterval(3 * 86400 + 3600), now: now) == "3d 1h" && TimeWords.countdown(now.addingTimeInterval(16 * 86400), now: now) == "16 days",
          "the countdown's forms")
    let cases: [(Double?, Bool, Level)] = [(nil, false, .none), (40, true, .none), (49.9, false, .green), (50, false, .amber), (79.9, false, .amber),
                                            (80, false, .red), (94.4, false, .red), (94.5, false, .crimson), (100, false, .crimson)]
    for (p, stale, want) in cases { check(Level.of(p, stale: stale) == want, "level of \(String(describing: p)) (stale \(stale)): \(want)") }
}

// ============ 5. credits from a reply already parsed ============
do {
    check(Credits.parse(["spend": ["enabled": true, "used": ["amount_minor": 420, "currency": "USD", "exponent": 2], "limit": ["amount_minor": 5000]]])
            .map { $0.used == 4.2 && $0.cap == 50 && $0.enabled } == true, "usage credits (spend) from a reply already parsed")
    let keys = (try? JSONSerialization.jsonObject(with: JSONEncoder().encode(Credits(enabled: true, used: 1, cap: nil, currency: "USD", out: false))) as? [String: Any])?.keys.sorted()
    check(keys == ["currency", "enabled", "out", "used"], "Credits' JSON keys: \(keys ?? [])")
}

// ============ 6. the library stays shareable: Foundation only, no app's paths, files, words or state ============
do {
    let core = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        .appendingPathComponent("Core")
    let files = ((try? FileManager.default.contentsOfDirectory(atPath: core.path)) ?? []).filter { $0.hasSuffix(".swift") }.sorted()
    var found: [String] = []
    for f in files {
        let lines = ((try? String(contentsOf: core.appendingPathComponent(f), encoding: .utf8)) ?? "").components(separatedBy: "\n")
        for (i, l) in lines.enumerated() {
            let code = l.components(separatedBy: "//").first ?? ""        // comments may name things; code may not
            // (Combine for the feed alone, and only where there is one: ProfileCore builds on Linux too)
            if l.hasPrefix("import "), l != "import Foundation", !(f == "Feed.swift" && l == "import Combine" && lines[i - 1] == "#if canImport(Combine)") {
                found.append("\(f):\(i + 1) \(l)")
            }
            for bad in ["usage-n-uf", "status/", "accounts.json", "config.json", "Privacy", "UserDefaults", "NSWorkspace", "NSRunningApplication",
                        "FileManager", "contentsOf:", "static var ", "nonisolated(unsafe)"] where code.contains(bad) {
                found.append("\(f):\(i + 1) \(bad)")
            }
            // an app's words for a full limit and its source stay in the app (the data stays here)
            for bad in ["reset time unknown", "\"in \"", "\"5-hour\"", "\"Week\"", "\"Anthropic\""] where code.contains(bad) {
                found.append("\(f):\(i + 1) \(bad)")
            }
            // nor do comments name an app's screens or files ("alert" stays allowed: whether numbers call for one is Core's data)
            for bad in ["▸", "receipt", "Dock", "Settings"] where l.contains(bad) { found.append("\(f):\(i + 1) \(bad) (comment)") }
            // (card and menu as whole words: "@discardableResult" or "discard" are no screen)
            if l.range(of: #"\b[Cc]ards?\b|\b[Mm]enus?\b"#, options: .regularExpression) != nil { found.append("\(f):\(i + 1) card or menu (comment)") }
        }
    }
    check(files.count >= 5 && found.isEmpty, "Core/ (\(files.count) files): Foundation only, no app paths, files, wording or global state: \(found)")
}

// ============ 7. the headline: whose numbers a headline may show, and how ============
do {
    let now = t0
    func who(_ n: Int?, _ email: String?, org: String? = nil, _ source: AccountIdentity.Source = .guessed) -> AccountIdentity {
        AccountIdentity(account: n.map(uuid), email: email, organization: org, source: source)
    }
    let pat = who(2, "pat@example.com"), mo = who(3, "mo@example.com")
    // cl_audit's thresholds (fresh for the read interval plus a minute, never hidden, a last-known full left out) and
    // cl_quick's (under 5 minutes fresh, last known to an hour with a dated full kept, hidden after)
    let audit = Headline.Ages(freshFor: 6 * 60), quick = Headline.Ages(freshFor: 5 * 60, hiddenAfter: 3600, datedFullStays: true)
    let ahead = now.addingTimeInterval(3600)
    func answer(_ o: Headline.Owner, signedIn: Bool = true, age: TimeInterval? = 60, ages: Headline.Ages = audit) -> Headline.Answer {
        Headline.of(o, signedIn: signedIn, readAt: age.map { now.addingTimeInterval(-$0) }, now: now, ages: ages)
    }
    func limit(_ a: Headline.Answer, _ p: Double?, _ resets: Date? = nil, age: TimeInterval = 60, split: Bool = true) -> Headline.Limit? {
        a.limit(p, resets: resets, readAt: now.addingTimeInterval(-age), split: split, now: now)
    }

    // the profile's own numbers: shown, the plan, and they act
    let own = answer(Headline.Owner(signIn: mo, reading: mo))
    check(own.split == nil && !own.otherReading && own.numbers() && own.plan() && own.readTime && own.acts
          && limit(own, 100, ahead) == Headline.Limit(percent: 100, resets: ahead, lastKnown: false), "the profile's own fresh numbers: shown, full acts")

    // the split, as a resolver decided it (cl_audit) and as compared here (cl_quick)
    let decided = answer(Headline.Owner(inUse: pat, signIn: mo, differs: true, switchWaits: true))
    check(decided.split == Headline.Split(switchWaits: true) && !decided.numbers() && !decided.plan() && decided.readTime
          && limit(decided, 40) == nil, "the split (decided): no numbers, no plan, its read time; the switch waiting carried")
    check(decided.numbers(split: false) && decided.plan(split: false) && limit(decided, 40, split: false)?.percent == 40,
          "…the sign-in's own numbers for its labelled line (split false)")
    // a caller that names the numbers' own account in the split (cl_audit's "<address> · Terminal"): the numbers show there
    let owned = Headline.Ages(freshFor: 6 * 60, splitShowsNumbersOwner: true)
    let namedSplit = answer(Headline.Owner(inUse: pat, signIn: mo, differs: true), ages: owned)
    check(namedSplit.split != nil && namedSplit.numbers() && namedSplit.plan() && limit(namedSplit, 100, ahead) == Headline.Limit(percent: 100, resets: ahead, lastKnown: false)
          && namedSplit.acts, "splitShowsNumbersOwner: the split still said, its numbers and plan shown, a fresh full one acting, as the numbers' own account's")
    let namedOld = answer(Headline.Owner(inUse: pat, signIn: mo, differs: true), age: 10 * 60, ages: owned)
    check(namedOld.numbers() && !namedOld.acts && limit(namedOld, 100, ahead, age: 10 * 60) == nil && limit(namedOld, 40, age: 10 * 60)?.lastKnown == true,
          "...and by the same age rules: 10 minutes old last known, a full one left out")
    check(!answer(Headline.Owner(inUse: pat, signIn: mo, differs: true)).numbers() && Headline.Ages(freshFor: 60).splitShowsNumbersOwner == false,
          "off by default: the split shows no numbers")
    check(answer(Headline.Owner(inUse: pat, signIn: pat, differs: true)).split != nil && answer(Headline.Owner(inUse: pat, signIn: mo, differs: false)).split == nil,
          "a decided answer wins over the identities")
    check(answer(Headline.Owner(inUse: pat, signIn: mo)).split == Headline.Split(switchWaits: false)
          && answer(Headline.Owner(inUse: pat, signIn: who(2, "other@example.com"))).split == nil, "compared here: by the ids when both have one")
    check(answer(Headline.Owner(inUse: who(2, "pat@example.com", org: uuid(51)), signIn: who(5, "pat@example.com", org: uuid(51)))).split != nil,
          "both ids known: the ids decide, even on one address (a personal plan and a team seat)")
    let process = who(nil, "Pat@example.com", org: uuid(51), .verified)
    check(answer(Headline.Owner(inUse: who(2, "pat@example.com", org: uuid(51)), signIn: process)).split == nil
          && answer(Headline.Owner(inUse: who(2, "pat@example.com", org: uuid(52)), signIn: process)).split != nil
          && answer(Headline.Owner(inUse: mo, signIn: process)).split != nil,
          "an identity without an id (a running process's): by address (any case) and organisation")
    // with organisation names (a running claude names its organisation by name only): the one comparison decides
    func named(_ n: Int?, _ email: String?, org: String? = nil, name: String?) -> AccountIdentity {
        AccountIdentity(account: n.map(uuid), email: email, organization: org, organizationName: name, source: n == nil ? .verified : .guessed)
    }
    let teamWord = named(nil, "wu@example.com", name: "Example Team")
    check(answer(Headline.Owner(inUse: named(2, "wu@example.com", org: uuid(52), name: "EXAMPLE TEAM"), signIn: teamWord)).split == nil
          && answer(Headline.Owner(inUse: named(2, "wu@example.com", org: uuid(51), name: "Wu Personal"), signIn: teamWord)).split != nil,
          "names: the same organisation in any case is no split; the other seat on the address is one")
    check(answer(Headline.Owner(inUse: who(nil, "wu@example.com"), signIn: teamWord)).split != nil
          && answer(Headline.Owner(reading: teamWord, label: who(nil, "wu@example.com"))).otherReading
          && answer(Headline.Owner(reading: teamWord, label: named(nil, "wu@example.com", name: "example team"))).otherReading == false,
          "names: an address alone against a named organisation is a seat not known, never shown as the same (no split hidden, no label taken)")
    check(who(nil, "wu@example.com").sameAccount(named(2, "wu@example.com", org: uuid(51), name: "Wu Personal"))
          && !teamWord.addressOnly && !teamWord.sameAccount(named(2, "wu@example.com", org: uuid(51), name: "Wu Personal"))
          && teamWord.sameAccount(named(2, "wu@example.com", org: uuid(52), name: "Example Team")),
          "the owner rule: a word naming its organisation isn't address-only, so it never takes the other seat by the address")
    check(answer(Headline.Owner(inUse: nil, signIn: mo, differs: true)).split == nil && answer(Headline.Owner(inUse: pat, signIn: nil, differs: true)).split == nil,
          "no account in use apart from the sign-in, or no sign-in: no split")
    check(answer(Headline.Owner(inUse: pat, signIn: mo, differs: true, elsewhere: true)).split == nil,
          "the sign-in on another profile's account in use: its numbers are that profile's, no split here")

    // numbers whose account couldn't be confirmed: as read, never full, and they decide no split
    let unsure = answer(Headline.Owner(inUse: pat, signIn: mo, differs: true, unconfirmed: true))
    check(unsure.split == nil && unsure.numbers() && !unsure.acts && limit(unsure, 100, ahead) == nil && limit(unsure, 70)?.percent == 70,
          "unconfirmed: no split, numbers as read, a full one left out")
    check(limit(answer(Headline.Owner(unconfirmed: true), ages: quick), 100, ahead) == Headline.Limit(percent: 100, resets: ahead, lastKnown: true),
          "…kept dated full limits (cl_quick's): as last known, never as acting")

    // another reading: stale, or labelled for another account than it was read for
    let stale = answer(Headline.Owner(reading: mo, readStale: true))
    check(stale.otherReading && !stale.numbers() && !stale.numbers(split: false) && !stale.plan(split: false) && !stale.readTime,
          "a stale reading: no numbers anywhere, no plan, no read time")
    let mislabelled = answer(Headline.Owner(reading: who(nil, "mo@example.com"), label: who(nil, "pat@example.com")))
    check(mislabelled.otherReading && !mislabelled.numbers(), "labelled for another account than it was read for: none")
    check(!answer(Headline.Owner(reading: who(nil, "MO@example.com"), label: who(nil, "mo@example.com"))).otherReading
          && !answer(Headline.Owner(reading: nil, label: who(nil, "mo@example.com"))).otherReading, "the same address in another case, or no reading named: its own")

    // signed out or expired: no numbers at all, the plan stays
    let out = answer(Headline.Owner(), signedIn: false)
    check(!out.numbers() && !out.numbers(split: false) && out.plan() && out.readTime && limit(out, 30) == nil, "signed out: no numbers, the plan and the read time stay")

    // by age, cl_audit's thresholds: fresh for 6 minutes; then last known, a full limit left out; never hidden
    check(answer(Headline.Owner(), age: 5 * 60).acts && limit(answer(Headline.Owner(), age: 5 * 60), 100, ahead)?.percent == 100, "5 minutes old: acts")
    let audOld = answer(Headline.Owner(), age: 7 * 60)
    check(audOld.age == .lastKnown && !audOld.acts && limit(audOld, 100, ahead, age: 7 * 60) == nil
          && limit(audOld, 60, ahead, age: 7 * 60) == Headline.Limit(percent: 60, resets: ahead, lastKnown: true), "7 minutes old: last known, a full limit left out")
    check(answer(Headline.Owner(), age: 2 * 86400).numbers() && answer(Headline.Owner(), age: nil).age == .undated && answer(Headline.Owner(), age: nil).acts,
          "never hidden by age (cl_audit's); undated numbers act")
    // cl_quick's: under 5 minutes fresh, to an hour last known (a dated full stays grey until its reset), hidden after
    let q10 = answer(Headline.Owner(), age: 10 * 60, ages: quick)
    check(q10.age == .lastKnown && limit(q10, 100, ahead, age: 10 * 60) == Headline.Limit(percent: 100, resets: ahead, lastKnown: true)
          && limit(q10, 100, nil, age: 10 * 60) == Headline.Limit(percent: 100, resets: nil, lastKnown: true) && !q10.acts,
          "cl_quick's 10 minutes: a dated full stays as last known; a dateless 100% too, grey with no reset, never acting")
    check(limit(answer(Headline.Owner(), age: 10 * 60, ages: Headline.Ages(freshFor: 360)), 100, nil, age: 10 * 60) == nil,
          "...a caller that keeps no dated fulls (cl_audit's) leaves a last-known dateless 100% out, as before")
    // the hour's edge: 3600 s still last known, 3601 s hidden
    check(answer(Headline.Owner(), age: 3600, ages: quick).age == .lastKnown && answer(Headline.Owner(), age: 3601, ages: quick).age == .hidden
          && limit(answer(Headline.Owner(), age: 3601, ages: quick), 100, nil, age: 3601) == nil,
          "3600 s: last known; 3601 s: hidden, and a dateless 100% goes with it")
    check(!answer(Headline.Owner(), age: 2 * 3600, ages: quick).numbers() && answer(Headline.Owner(), age: 2 * 3600, ages: quick).age == .hidden,
          "cl_quick's over an hour: hidden")
    // ...except a dated full, kept grey until its reset however old the reading (the caller keeps dated fulls)
    let q2h = answer(Headline.Owner(), age: 2 * 3600, ages: quick), far = now.addingTimeInterval(3 * 86400)
    check(q2h.datedFullOnly() && limit(q2h, 100, far, age: 2 * 3600) == Headline.Limit(percent: 100, resets: far, lastKnown: true)
          && limit(q2h, 40, far, age: 2 * 3600) == nil && limit(q2h, 100, nil, age: 2 * 3600) == nil && !q2h.acts,
          "cl_quick's two hours: a full limit with its reset ahead still shows, last known; nothing else, never a dateless 100%")
    let a2h = answer(Headline.Owner(), age: 2 * 3600, ages: Headline.Ages(freshFor: 360, hiddenAfter: 3600))
    check(!a2h.datedFullOnly() && limit(a2h, 100, far, age: 2 * 3600) == nil
          && !answer(Headline.Owner(), signedIn: false, age: 2 * 3600, ages: quick).datedFullOnly(),
          "...not for a caller that keeps no dated fulls, nor signed out")

    // a limit whose reset has passed: no percent, no reset (the one rule, Freshness.current)
    check(limit(own, 55, now.addingTimeInterval(-1)) == Headline.Limit(percent: nil, resets: nil, lastKnown: false)
          && Freshness.current(55, resets: now, now: now).percent == nil && Freshness.current(55, resets: now, now: now).resets == nil
          && Freshness.current(55, resets: ahead, now: now).percent == 55 && Freshness.current(55, resets: ahead, now: now).resets == ahead
          && ScopedLimit(name: "Fable", percent: 9, resets: now).current(now: now) == ScopedLimit(name: "Fable", percent: nil, resets: nil),
          "a reset that has passed: no percent and no reset, a model's limit keeps its name")
}

// ============ 8. the display: one "what to show" value per profile ============
do {
    let now = t0
    func who(_ n: Int?, _ email: String?) -> AccountIdentity { AccountIdentity(account: n.map(uuid), email: email, organization: nil, source: .guessed) }
    let pat = who(2, "pat@example.com"), mo = who(3, "mo@example.com")
    // cl_audit's thresholds (fresh 6 minutes, grey after 30) and cl_quick's (fresh 5, grey once last known, hidden after an hour)
    let audit = Headline.Ages(freshFor: 6 * 60, greyAfter: 30 * 60)
    let quick = Headline.Ages(freshFor: 5 * 60, hiddenAfter: 3600, datedFullStays: true)
    let ahead = now.addingTimeInterval(3600)
    func read(_ week: Double?, five: Double? = 12, age: TimeInterval = 60, resets: Date? = nil) -> Usage {
        Usage(fiveHour: five, fiveHourResets: ahead, weekly: week, weeklyResets: resets ?? ahead,
              fetchedAt: now.addingTimeInterval(-age), source: "test")
    }
    func make(_ u: Usage?, sign: ProfileDisplay.SignIn = .ok, other: Bool = false, inUse: Bool = true, ages: Headline.Ages = audit,
              note: String? = nil) -> ProfileDisplay {
        makeFor(Headline.Owner(), u, sign: sign, other: other, inUse: inUse, note: note, ages: ages)
    }
    func makeFor(_ o: Headline.Owner, _ u: Usage?, sign: ProfileDisplay.SignIn = .ok, other: Bool = false, inUse: Bool = true,
              clash: ProfileDisplay.Clash? = nil, note: String? = nil, splitTo: String? = nil, ages: Headline.Ages = audit) -> ProfileDisplay {
        let a = Headline.of(o, signedIn: sign != .expired && sign != .signedOut, readAt: u?.fetchedAt, now: now, ages: ages)
        return ProfileDisplay.make(a, read: u, sign: sign, otherAccount: other, inUse: inUse, clash: clash, note: note, splitTo: splitTo,
                                   ages: ages, now: now)
    }

    // the profile's own fresh numbers: shown, full acts, lit, no key, the caller's line
    let own = make(read(100), note: "a line")
    check(own.usage?.weekly == 100 && own.none == nil && own.tier == .fresh && own.full == FullLimit(kind: .week, resets: ahead)
          && own.lamp && own.key == nil && own.line == .given("a line") && !own.grey && own.readAt == now.addingTimeInterval(-60),
          "fresh: the numbers, the full week, the lamp lit, no key, the caller's line")
    check(own.level(60) == .amber && own.level(96) == .crimson, "the level, as the shared rule")

    // the tiers: last known (a full one left out, nothing full), grey past greyAfter; cl_quick's grey at once, hidden after an hour
    let known = make(read(100, age: 10 * 60))
    check(known.tier == .lastKnown && known.usage?.weekly == nil && known.usage?.fiveHour == 12 && known.full == nil && !known.grey,
          "10 minutes (cl_audit's): last known, the full week left out, nothing full, not grey")
    let grey = make(read(40, age: 31 * 60))
    check(grey.tier == .stale && grey.grey && grey.usage?.weekly == 40 && grey.level(40) == .none && grey.full == nil,
          "31 minutes (cl_audit's): grey, the numbers kept, their level none")
    let q10 = make(read(100, age: 10 * 60), ages: quick)
    check(q10.tier == .stale && q10.usage?.weekly == 100 && q10.full == nil, "10 minutes (cl_quick's): grey at once, a dated full kept but never acting")
    let low = Headline.Ages(freshFor: 6 * 60, greyAfter: 60)
    check(make(read(40, age: 3 * 60), ages: low).tier == .fresh && make(read(40, age: 7 * 60), ages: low).tier == .stale,
          "a greyAfter below freshFor counts as freshFor: never grey while fresh, grey once last known")
    check(own.full(now: now) == own.full && own.full(now: ahead) == nil && own.full(now: ahead.addingTimeInterval(-1)) != nil,
          "full(now:): the full limit until its reset passes, drawn later")
    let qOld = make(read(40, age: 2 * 3600), ages: quick)
    check(qOld.usage == nil && qOld.none == .hidden && qOld.tier == .stale && qOld.grey, "two hours (cl_quick's): hidden")
    let qFull = make(read(100, age: 2 * 3600, resets: now.addingTimeInterval(86400)), ages: quick)
    check(qFull.usage?.weekly == 100 && qFull.usage?.fiveHour == nil && qFull.none == nil && qFull.tier == .stale && qFull.full == nil,
          "two hours (cl_quick's) with the week full until tomorrow: only that full week shows, grey, never acting")
    check(qFull.heldBack == HeldBack(window: .week, resets: now.addingTimeInterval(86400), refused: false) && qFull.hasFiveHour,
          "...and it is what holds the profile back (held back, never acting)")
    // a standing refusal with no full number, read two hours ago: still held back until its known end (dated fulls kept)
    func display(_ u: Usage?, ages: Headline.Ages, refusal: Refusal?, signedIn: Bool = true) -> ProfileDisplay {
        let a = Headline.of(Headline.Owner(), signedIn: signedIn, readAt: u?.fetchedAt, now: now, ages: ages)
        return ProfileDisplay.make(a, read: u, sign: signedIn ? .ok : .signedOut, inUse: true, ages: ages, refusal: refusal, now: now)
    }
    let refusedUntil = Refusal(until: now.addingTimeInterval(1800), at: now.addingTimeInterval(-2 * 3600), on: .unknown)
    let refused = display(read(53, five: 30, age: 2 * 3600), ages: quick, refusal: refusedUntil)
    check(refused.usage == nil && refused.none == .hidden && refused.full == nil
          && refused.heldBack == HeldBack(window: .any, resets: now.addingTimeInterval(1800), refused: true),
          "a refusal past the hour (cl_quick's): no numbers, but held back until its known end, never acting")
    check(display(read(53, five: 30, age: 2 * 3600), ages: audit, refusal: refusedUntil).heldBack == nil
          && display(read(53, five: 30, age: 2 * 3600), ages: quick, refusal: Refusal(until: nil, at: now, on: .unknown)).heldBack == nil
          && display(read(53, five: 30, age: 2 * 3600), ages: quick, refusal: refusedUntil, signedIn: false).heldBack == nil,
          "...not for a caller that keeps no dated fulls, nor one with no known end, nor signed out")
    check(display(read(53, five: 30, age: 60), ages: audit, refusal: Refusal(until: nil, at: now, on: .unknown)).heldBack?.refused == true
          && display(read(100, age: 60), ages: audit, refusal: nil).heldBack == HeldBack(window: .week, resets: ahead, refused: false),
          "while the numbers act: whatever holds it back, a full limit or a refusal")
    // the week-only rule from the raw read, never the filtered numbers
    check(!display(read(40, five: nil, age: 60), ages: quick, refusal: nil).hasFiveHour
          && display(read(40, five: 12, age: 2 * 3600), ages: quick, refusal: nil).hasFiveHour
          && display(read(40, five: 12, age: 2 * 3600), ages: quick, refusal: nil).usage == nil,
          "hasFiveHour from the raw read: week-only hides the row; a 5-hour number the filter drops keeps it")
    // past the hour: a dateless full 5-hour never hides the dated full week; and only that limit shows, no credits
    let tomorrow = now.addingTimeInterval(86400)
    var mixed = Usage(fiveHour: 100, fiveHourResets: nil, weekly: 100, weeklyResets: tomorrow, fetchedAt: now.addingTimeInterval(-2 * 3600), source: "test")
    mixed.credits = Credits(enabled: true, used: 1, cap: nil, currency: "USD", out: false)
    let mixedShown = display(mixed, ages: quick, refusal: nil)
    check(mixedShown.heldBack == HeldBack(window: .week, resets: tomorrow, refused: false) && mixedShown.usage?.weekly == 100
          && mixedShown.usage?.fiveHour == nil && mixedShown.usage?.credits == nil,
          "a dateless full 5-hour is left out: the dated full week holds it back and is all that shows, without the credits")
    check(display(mixed, ages: quick, refusal: nil).hasFiveHour && display(Usage(fiveHour: 100, fiveHourResets: nil, weekly: 40, weeklyResets: tomorrow,
          fetchedAt: now.addingTimeInterval(-2 * 3600), source: "test"), ages: quick, refusal: nil).heldBack == nil,
          "...and a dateless full alone past the hour holds nothing back there")

    // the split: no numbers, the account in use's lamp, the key to it (not while a switch waits, not without its address)
    let splitOwner = Headline.Owner(inUse: pat, signIn: mo, differs: true)
    let split = makeFor(splitOwner, read(100), note: "Usage: Claude Code on mo", splitTo: "pat@example.com")
    check(split.usage == nil && split.none == .split && split.full == nil && split.lamp && split.key == .logInCode(to: "pat@example.com")
          && split.line == .split(Headline.Split(switchWaits: false)) && split.split != nil && split.grey,
          "the split: no numbers, nothing full, lit, the key to the account in use, the split's line over the caller's")
    check(makeFor(Headline.Owner(inUse: pat, signIn: mo, differs: true, switchWaits: true), read(100), splitTo: "pat@example.com").key == nil
          && makeFor(splitOwner, read(100)).key == nil, "a switch waiting for the other app, or no address: no key")
    check(makeFor(splitOwner, read(100), sign: .expired, splitTo: "pat@example.com").key == .logIn
          && makeFor(splitOwner, read(100), sign: .expired).lamp, "the split with the sign-in run out: Log in first; the lamp stays the account in use's")

    // signed out, expired, unreadable, another account: the key and the lamp
    let out = make(read(40), sign: .signedOut), exp = make(read(40), sign: .expired)
    check(out.usage == nil && out.none == .signedOut && out.key == .logIn && !out.lamp && out.needsLogin
          && exp.none == .expired && exp.key == .logIn && !exp.lamp, "signed out or expired: no numbers, why, Log in, the lamp off")
    let unread = make(read(40), sign: .unreadable)
    check(unread.usage?.weekly == 40 && unread.key == nil && !unread.lamp, "a sign-in that can't be read: the numbers as read, no key, the lamp off")
    let other = make(read(40), other: true)
    check(other.key == .logIn && !other.lamp && other.otherAccount, "the sign-in on another account than the folder's: Log in, the lamp off")
    check(!make(read(40), inUse: false).lamp, "no account in use known: no lamp")

    // the clash: carried with the other profile's id, the lamp off; unconfirmed: said first, never full
    let clash = makeFor(Headline.Owner(inUse: pat, signIn: mo, differs: true, elsewhere: true), read(40), clash: ProfileDisplay.Clash(id: "home", name: "Home"))
    check(clash.clash == ProfileDisplay.Clash(id: "home", name: "Home") && !clash.lamp && clash.split == nil && clash.key == .logIn && clash.needsLogin,
          "another profile's account: the clash by id, no split, the lamp off, the one key Log in (to the profile's own account)")
    let unsure = makeFor(Headline.Owner(inUse: pat, signIn: mo, differs: true, unconfirmed: true), read(100), note: "a line")
    check(unsure.usage?.fiveHour == 12 && unsure.usage?.weekly == nil && unsure.full == nil && unsure.line == .unconfirmed,
          "unconfirmed: as read, never full, said first")

    // resets that have passed, nothing read, another reading
    let past = make(read(100, resets: now.addingTimeInterval(-1)))
    check(past.usage?.weekly == nil && past.usage?.weeklyResets == nil && past.usage?.fiveHour == 12 && past.full == nil,
          "the week's reset passed: no percent, no reset, nothing full")
    let empty = make(read(40, five: nil, resets: now.addingTimeInterval(-1)))
    check(empty.usage == nil && empty.none == .notRead, "every limit's reset passed: no numbers (nothing left)")
    check(make(nil).none == .notRead && make(nil).tier == .fresh && make(nil).grey, "nothing read: no numbers, grey")
    let stale = makeFor(Headline.Owner(reading: mo, readStale: true), read(40))
    check(stale.usage == nil && stale.none == .otherReading && stale.readAt == nil, "another reading: no numbers, no read time")
}


// ============ 10. the saved shapes, and the split for a caller that names the numbers' own account ============
do {
    let ann = "ann@example.com", bob = "bob@example.com"
    // the JSON keys are the shape every reader and writer shares: the exact list, so a renamed or dropped key is seen at once
    func keyList<T: Encodable>(_ v: T) -> [String] {
        let enc = JSONEncoder(); enc.dateEncodingStrategy = .secondsSince1970
        return ((try? JSONSerialization.jsonObject(with: enc.encode(v)) as? [String: Any])?.keys.sorted()) ?? []
    }
    check(keyList(ScopedLimit(name: "m", percent: 1, resets: t0)) == ["name", "percent", "resets"],
          "ScopedLimit's JSON keys: \(keyList(ScopedLimit(name: "m", percent: 1, resets: t0)))")
    let fullCredits = Credits(enabled: true, used: 1, cap: 2, currency: "USD", out: false, spentAt: t0)
    check(keyList(fullCredits) == ["cap", "currency", "enabled", "out", "spentAt", "used"], "Credits' JSON keys, every one: \(keyList(fullCredits))")
    // the split for a caller that names the numbers' own account (splitShowsNumbersOwner): the opt-in never overrides another reading, an unconfirmed owner, or a sign-in gone; split false stays the sign-in's own
    let named = Headline.Ages(freshFor: 360, hiddenAfter: 3600, splitShowsNumbersOwner: true)
    let ownerSplit = Headline.Owner(inUse: AccountIdentity(account: uuid(1), email: ann, organization: nil, source: .verified),
                                    signIn: AccountIdentity(account: uuid(2), email: bob, organization: nil, source: .verified), differs: true)
    let namedAnswer = Headline.of(ownerSplit, signedIn: true, readAt: t0.addingTimeInterval(-60), now: t0, ages: named)
    check(namedAnswer.numbers(split: false) && namedAnswer.numbers() && namedAnswer.plan(),
          "numbers(split: false) as before; with the opt-in numbers() too")
    var otherOwner = ownerSplit; otherOwner.readStale = true
    var unsureOwner = ownerSplit; unsureOwner.unconfirmed = true
    let otherAnswer = Headline.of(otherOwner, signedIn: true, readAt: t0, now: t0, ages: named)
    let unsureAnswer = Headline.of(unsureOwner, signedIn: true, readAt: t0, now: t0, ages: named)
    check(!otherAnswer.numbers() && !otherAnswer.plan() && unsureAnswer.split == nil && !unsureAnswer.acts
          && !Headline.of(ownerSplit, signedIn: false, readAt: t0, now: t0, ages: named).numbers(),
          "another reading, an unconfirmed owner (no split, never acting) and a sign-in gone still win over the opt-in")
}

// ============ 11. pace: the share of a window gone, the verdict, when a chip shows, and the spoken words ============
do {
    func near(_ a: Double?, _ b: Double, _ eps: Double = 1e-9) -> Bool { a.map { abs($0 - b) < eps } ?? false }
    let five = Pace.fiveHourWindow, week = Pace.weeklyWindow
    check(five == 18_000 && week == 604_800, "the windows: 5 hours and 7 days")
    // elapsed: at the start, mid-window, a reset passed, a reset farther than the window, none
    check(near(Pace.elapsed(t0.addingTimeInterval(five), five, now: t0), 0), "elapsed: a reset a whole window away is 0")
    check(near(Pace.elapsed(t0.addingTimeInterval(five / 2), five, now: t0), 50), "elapsed: mid-window is 50")
    check(near(Pace.elapsed(t0.addingTimeInterval(week - 3 * 86400), week, now: t0), 3 / 7 * 100), "elapsed: a week with 4 days to go is 3/7")
    check(near(Pace.elapsed(t0, five, now: t0), 100) && near(Pace.elapsed(t0.addingTimeInterval(-600), five, now: t0), 100),
          "elapsed: at the reset and past it is 100")
    check(near(Pace.elapsed(t0.addingTimeInterval(2 * five), five, now: t0), 0), "elapsed: a reset farther than the window is 0 (clamped)")
    check(Pace.elapsed(nil, five, now: t0) == nil && Pace.elapsed(t0, 0, now: t0) == nil && Pace.elapsed(t0, -1, now: t0) == nil,
          "elapsed: no reset, or a window that is not positive, is nil")
    check(Pace.elapsed(Date(timeIntervalSince1970: .nan), five, now: t0) == nil && Pace.elapsed(t0, five, now: Date(timeIntervalSince1970: .nan)) == nil,
          "elapsed: a NaN date is nil, not NaN")
    check(Pace.elapsed(t0.addingTimeInterval(100), .infinity, now: t0) == nil && Pace.elapsed(t0.addingTimeInterval(100), .nan, now: t0) == nil,
          "elapsed: an infinite or NaN window is nil, not 100")
    check(Pace.gone(.nan) == "0% of the window gone" && Pace.gone(.infinity) == "0% of the window gone" && Pace.gone(-.infinity) == "0% of the window gone"
          && Pace.gone(1e20) == "100% of the window gone" && Pace.gone(-5) == "0% of the window gone", "gone: not finite is 0, the rest held to 0…100, no trap")
    check(Pace.spoken(used: 5, elapsed: .nan, stale: false) == "0% of the window gone", "spoken: a NaN share doesn't trap")

    // the verdict: strict at exactly ±10 points, and just beyond each
    check(Pace.verdict(used: 50, elapsed: 40) == .onPace && Pace.verdict(used: 30, elapsed: 40) == .onPace, "verdict: exactly +10 and −10 are on pace")
    check(Pace.verdict(used: 50.1, elapsed: 40) == .ahead && Pace.verdict(used: 51, elapsed: 40) == .ahead, "verdict: just over +10 is ahead")
    check(Pace.verdict(used: 29.9, elapsed: 40) == .spare && Pace.verdict(used: 29, elapsed: 40) == .spare, "verdict: just under −10 is spare")
    check(Pace.verdict(used: 40, elapsed: 40) == .onPace && Pace.verdict(used: 0, elapsed: 0) == .onPace, "verdict: level is on pace")
    check(Set([Pace.Verdict.ahead, .onPace, .spare, .ahead]).count == 3, "Verdict is Hashable")
    check(Pace.Verdict.ahead.words == "ahead of pace" && Pace.Verdict.onPace.words == "on pace" && Pace.Verdict.spare.words == "room to spare",
          "the verdict's words")

    // when the chip shows, and each reason it doesn't
    check(Pace.shown(used: 38, elapsed: 31, stale: false) == .onPace && Pace.shown(used: 71, elapsed: 48, stale: false) == .ahead
          && Pace.shown(used: 22, elapsed: 64, stale: false) == .spare, "shown: a fresh number with a reset and a begun window shows its verdict")
    check(Pace.shown(used: 38, elapsed: 31, stale: true) == nil, "shown: an old number shows no chip")
    check(Pace.shown(used: nil, elapsed: 31, stale: false) == nil, "shown: no number, no chip")
    check(Pace.shown(used: 38, elapsed: nil, stale: false) == nil, "shown: no reset known, no chip")
    check(Pace.shown(used: 5, elapsed: 0.9, stale: false) == nil && Pace.shown(used: 5, elapsed: 0, stale: false) == nil
          && Pace.shown(used: 5, elapsed: 1, stale: false) == .onPace, "shown: under 1% of the window gone: no chip; at 1% it shows")
    check(Pace.shown(used: 100, elapsed: 50, stale: false) == nil && Pace.shown(used: 99.5, elapsed: 50, stale: false) == nil
          && Pace.shown(used: 99.4, elapsed: 50, stale: false) == .ahead, "shown: used rounding to 100 shows no chip; 99.4 still does")

    // the spoken words: rounded to the nearest whole percent, the verdict only where the chip shows
    check(Pace.gone(41.4) == "41% of the window gone" && Pace.gone(41.6) == "42% of the window gone"
          && Pace.gone(0.4) == "0% of the window gone" && Pace.gone(99.6) == "100% of the window gone", "gone: rounded to the nearest whole percent")
    check(Pace.spoken(used: 41, elapsed: 41.4, stale: false) == "41% of the window gone, on pace", "spoken: 41.4 with the chip: \(Pace.spoken(used: 41, elapsed: 41.4, stale: false) ?? "nil")")
    check(Pace.spoken(used: 10, elapsed: 41.6, stale: false) == "42% of the window gone, room to spare", "spoken: 41.6 rounds up, room to spare")
    check(Pace.spoken(used: 80, elapsed: 41.4, stale: false) == "41% of the window gone, ahead of pace", "spoken: ahead of pace")
    check(Pace.spoken(used: 5, elapsed: 0.4, stale: false) == "0% of the window gone", "spoken: 0.4: the share alone (under 1%, no chip)")
    check(Pace.spoken(used: 50, elapsed: 99.6, stale: false) == "100% of the window gone, room to spare", "spoken: 99.6 rounds to 100")
    check(Pace.spoken(used: 100, elapsed: 70, stale: false) == "70% of the window gone", "spoken: 100% used: the share alone")
    check(Pace.spoken(used: nil, elapsed: 30, stale: false) == "30% of the window gone", "spoken: no number: the share alone")
    check(Pace.spoken(used: 40, elapsed: nil, stale: false) == nil && Pace.spoken(used: 40, elapsed: 30, stale: true) == nil,
          "spoken: no reset or an old number says nothing")

    // A snapshot, not a guarantee: these are copies of the two apps' maths as they stood when the kit's Pace was written
    // (cl_audit Sources/StatusFace.swift `elapsed` and Modules/audit_ui/TimeGone.swift `PaceVerdict.of`; cl_quick
    // Sources/Pace.swift `QCPace`). They show the kit gives the same numbers for the same inputs today; the apps can change
    // their own copies without these checks noticing. The agreement is proven only once both apps delete their copies and
    // call the kit.
    func auditElapsed(_ resets: Date?, _ window: TimeInterval, now: Date) -> Double? {
        guard let resets, window > 0 else { return nil }
        return min(max(1 - resets.timeIntervalSince(now) / window, 0), 1) * 100
    }
    func auditVerdict(percent: Double?, elapsed: Double?, stale: Bool = false) -> Pace.Verdict? {
        guard !stale, let p = percent, let e = elapsed, !AtLimit.isFull(p), e >= 1 else { return nil }
        let d = p - e
        return d > 10 ? .ahead : d < -10 ? .spare : .onPace
    }
    func quickShown(used: Double?, elapsed: Double?, stale: Bool) -> Pace.Verdict? {
        guard !stale, used != nil, let elapsed, elapsed >= 1, let used, used.rounded() < 100 else { return nil }
        let d = used - elapsed
        return d > 10.0 ? .ahead : d < -10.0 ? .spare : .onPace
    }
    func quickSpoken(used: Double?, elapsed: Double?, stale: Bool) -> String? {
        guard !stale, let elapsed else { return nil }
        let gone = "\(Int(elapsed.rounded()))% of the window gone"
        guard let pace = quickShown(used: used, elapsed: elapsed, stale: stale) else { return gone }
        return gone + ", " + pace.words
    }
    // fixtures: (seconds left to the reset, window, the share both apps give)
    let fixtures: [(Double, TimeInterval, Double)] = [
        (18_000, 18_000, 0), (9_000, 18_000, 50), (10_800, 18_000, 40), (0, 18_000, 100), (-30, 18_000, 100), (40_000, 18_000, 0),
        (604_800, 604_800, 0), (302_400, 604_800, 50),
    ]
    for (left, window, want) in fixtures {
        let resets = t0.addingTimeInterval(left)
        check(near(Pace.elapsed(resets, window, now: t0), want) && near(auditElapsed(resets, window, now: t0), want),
              "fixture: \(left) s left of \(window) s is \(want) in the kit and in cl_audit's formula")
    }
    // 4 days left of a week: 3/7 of it gone (42.857…)
    check(near(Pace.elapsed(t0.addingTimeInterval(345_600), week, now: t0), 300.0 / 7) && near(auditElapsed(t0.addingTimeInterval(345_600), week, now: t0), 300.0 / 7),
          "fixture: 4 days left of a week is 300/7 in the kit and in cl_audit's formula")
    // and over a grid: the same elapsed, the same chip (cl_audit's and cl_quick's), the same spoken words (cl_quick's)
    var grid = 0, differ: [String] = []
    let lefts: [Double] = [-100, 0, 100, 179, 180, 900, 4_500, 9_000, 13_500, 17_820, 17_900, 18_000, 25_000]
    let useds: [Double?] = [nil, 0, 0.4, 5, 29.9, 30, 40, 50, 50.1, 61, 99.4, 99.5, 99.6, 100, 120]
    for window in [five, week] {
        for left in lefts {
            let resets: Date? = left == 25_000 ? nil : t0.addingTimeInterval(left * window / five)
            let e = Pace.elapsed(resets, window, now: t0)
            if e != auditElapsed(resets, window, now: t0) { differ.append("elapsed \(left)/\(window)") }
            for used in useds {
                for stale in [false, true] {
                    grid += 1
                    if Pace.shown(used: used, elapsed: e, stale: stale) != auditVerdict(percent: used, elapsed: e, stale: stale)
                        || Pace.shown(used: used, elapsed: e, stale: stale) != quickShown(used: used, elapsed: e, stale: stale)
                        || Pace.spoken(used: used, elapsed: e, stale: stale) != quickSpoken(used: used, elapsed: e, stale: stale) {
                        differ.append("\(String(describing: used)) of \(String(describing: e)) stale \(stale)")
                    }
                }
            }
        }
    }
    check(grid > 600 && differ.isEmpty, "kit, cl_audit's formula and cl_quick's agree on \(grid) inputs: \(differ.prefix(5))")
    // cl_quick's own spoken fixtures (its comments and checks): "41% of the window gone, on pace", the share alone at 0% and at 100% used
    check(quickSpoken(used: 41, elapsed: 41.4, stale: false) == Pace.spoken(used: 41, elapsed: 41.4, stale: false)
          && quickSpoken(used: 5, elapsed: 0.4, stale: false) == Pace.spoken(used: 5, elapsed: 0.4, stale: false)
          && quickSpoken(used: 100, elapsed: 70, stale: false) == Pace.spoken(used: 100, elapsed: 70, stale: false),
          "cl_quick's spoken fixtures equal the kit's")
}

print("core checks: \(passed) passed, \(failed) failed")
exit(failed == 0 ? 0 : 1)
