import Foundation
import Testing
@testable import ProfileCore

@Suite struct FreshnessPolicyTests {
    typealias Stage = FreshnessPolicy.Stage
    static let read = Date(timeIntervalSince1970: 1_800_000_000)
    let policy = FreshnessPolicy.standard

    /// The stage of a number read `age` seconds ago; `resets`: seconds from now.
    func stage(_ age: TimeInterval, _ percent: Double? = 40, resets: TimeInterval? = nil) -> Stage? {
        let now = Self.read + age
        return policy.stage(usedPercent: percent, resetsAt: resets.map { now + $0 }, observedAt: Self.read, now: now)
    }
    func minutes(_ m: Double, _ s: Double = 0) -> TimeInterval { m * 60 + s }

    @Test func theLadder() {
        #expect(policy == FreshnessPolicy(agingAfter: 900, maxAge: 1800, clockSkew: 5) && policy.clockSkew == SurfaceSnapshot.clockSkew)
        for (age, want) in [(0, Stage.fresh), (minutes(14, 59), .fresh), (minutes(14, 59.999), .fresh), (minutes(15), .aging), (minutes(15, 0.001), .aging),
                            (minutes(29, 59), .aging), (minutes(29, 59.999), .aging), (minutes(30), .stale), (minutes(30, 0.001), .stale), (86_400 * 30, .stale)] {
            #expect(policy.stage(observedAt: Self.read, now: Self.read + age) == want, "\(age) s, by age alone")
            #expect(stage(age) == want && stage(age, resets: 3600) == want && stage(age, nil) == want, "\(age) s")
        }
        #expect(Stage.fresh.counts && Stage.aging.counts && Stage.held.counts && !Stage.stale.counts)
    }

    @Test func aClockAheadIsBelievedForFiveSeconds() {
        #expect(stage(-4.999) == .fresh && stage(-5) == .fresh && stage(-5.001) == nil && stage(-60) == nil)
        // a full limit is no exception: nobody can have read it then
        #expect(stage(-5, 100, resets: 60) == .held && stage(-5.001, 100, resets: 60) == nil)
        #expect(policy.stage(observedAt: Self.read, now: Self.read - 5.001) == nil)
    }

    @Test func aFullLimitIsHeldUntilItResets() {
        for age in [0, minutes(14, 59), minutes(15), minutes(29, 59), minutes(30), minutes(60 * 24 * 6)] {
            #expect(stage(age, 100, resets: 1) == .held && stage(age, 100, resets: 0.001) == .held, "before the reset, \(age) s old")
            #expect(stage(age, 100, resets: 0) == nil, "at the reset")
            #expect(stage(age, 100, resets: -0.001) == nil && stage(age, 100, resets: -3600) == nil, "after it")
        }
        // as a person reads it: 99.5 is 100, and past the limit is full too
        #expect(stage(minutes(40), 99.5, resets: 60) == .held && stage(minutes(40), 104, resets: 60) == .held && stage(minutes(40), 99.49, resets: 60) == .stale)
        // no reset known: nothing says how long, so it ages
        #expect(stage(minutes(1), 100) == .fresh && stage(minutes(20), 100) == .aging && stage(minutes(30), 100) == .stale)
    }

    @Test func aPassedResetLeavesNothingToShow() {
        #expect(stage(60, 40, resets: 0.001) == .fresh && stage(60, 40, resets: 0) == nil && stage(60, 40, resets: -1) == nil && stage(60, nil, resets: 0) == nil)
    }

    @Test func wildDatesDontCount() {
        #expect(policy.stage(observedAt: nil, now: Self.read) == nil && policy.stage(usedPercent: 100, resetsAt: .distantFuture, observedAt: nil, now: Self.read) == nil)
        let nan = Date(timeIntervalSinceReferenceDate: .nan)
        #expect(policy.stage(observedAt: nan, now: Self.read) == nil && policy.stage(observedAt: Self.read, now: nan) == nil)
        #expect(policy.stage(usedPercent: 40, resetsAt: nan, observedAt: Self.read, now: Self.read) == nil)
        #expect(policy.stage(usedPercent: 100, resetsAt: nan, observedAt: Self.read, now: Self.read) == nil)
        let degraded = SurfaceSnapshot(asOf: Self.read, maxAge: policy.maxAge, meters: [.init(id: "weekly", used: ExactDecimal(40), resetsAt: nan, observedAt: Self.read)]).degraded(at: Self.read)
        #expect(degraded.meters[0].isCleared)
        #expect(policy.stage(observedAt: .distantPast, now: Self.read) == .stale && policy.stage(observedAt: .distantFuture, now: Self.read) == nil)
    }

    @Test func otherAges() {
        let quick = FreshnessPolicy(agingAfter: 10, maxAge: 20)
        #expect(quick.stage(observedAt: Self.read, now: Self.read + 9) == .fresh && quick.stage(observedAt: Self.read, now: Self.read + 10) == .aging && quick.stage(observedAt: Self.read, now: Self.read + 20) == .stale)
        // nothing ages below its own end, and nothing is fresh with no age allowed
        #expect(FreshnessPolicy(agingAfter: 60, maxAge: 20).stage(observedAt: Self.read, now: Self.read + 20) == .stale)
        #expect(FreshnessPolicy(maxAge: 0).stage(observedAt: Self.read, now: Self.read - 3) == .stale)
    }

    /// As time passes a number only gets older, a held one leaves only at its reset, and the snapshot's rule agrees on what is stale.
    @Test func onlyEverOlder() {
        var g = Seeded(7)
        func order(_ s: Stage?) -> Int { switch s { case .fresh?, .held?: 0; case .aging?: 1; case .stale?: 2; case nil: 3 } }
        for _ in 0..<3000 {
            let percent = [nil, 100, Double.random(in: 0...99, using: &g)].randomElement(using: &g)!
            let resets = Bool.random(using: &g) ? Self.read + .random(in: 0...7200, using: &g) : nil
            let a = Self.read + .random(in: -5...5400, using: &g), b = a + .random(in: 0...5400, using: &g)
            let x = policy.stage(usedPercent: percent, resetsAt: resets, observedAt: Self.read, now: a), y = policy.stage(usedPercent: percent, resetsAt: resets, observedAt: Self.read, now: b)
            #expect(order(x) <= order(y))
            #expect((x == .held) == (percent == 100 && resets.map { $0 > a } == true))
            if x == .held { #expect(y == (resets! > b ? .held : nil)) }
            guard let percent, x != .held else { continue }
            let m = SurfaceSnapshot(asOf: Self.read, maxAge: policy.maxAge, meters: [.init(id: "weekly", used: ExactDecimal(Int(percent)), resetsAt: resets, observedAt: Self.read)]).degraded(at: a).meters[0]
            #expect(m.isCleared == (x == nil) && (m.freshness == .fresh) == (x?.counts == true))
        }
    }
}
