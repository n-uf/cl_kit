import Foundation
import Testing
@testable import ProfileCore

@Suite struct SurfaceSnapshotTests {
    typealias Meter = SurfaceSnapshot.Meter
    static let t0 = Date(timeIntervalSince1970: 1_800_000_000)
    static func at(_ s: TimeInterval) -> Date { t0.addingTimeInterval(s) }

    static func one(observed: TimeInterval = 0, resets: TimeInterval? = 3600, maxAge: TimeInterval = 60) -> SurfaceSnapshot {
        SurfaceSnapshot(asOf: t0, maxAge: maxAge, meters: [Meter(id: "five_hour", used: ExactDecimal("97.50"), resetsAt: resets.map(at), observedAt: at(observed),
                                                                 level: .crimson, pace: .ahead, blocks: true)])
    }

    /// The borders as agent-usage-model has them (select.rs): `t > as_of + 5` doesn't count, `end <= as_of` is over, `age < max_age` is fresh.
    @Test func bordersOfTheContract() {
        func m(_ s: SurfaceSnapshot, _ now: TimeInterval) -> Meter { s.degraded(at: Self.at(now)).meters[0] }
        // the clock ahead: 5 seconds are believed, more isn't
        #expect(!m(Self.one(observed: 5), 0).isCleared && m(Self.one(observed: 5), 0).freshness == .fresh)
        #expect(m(Self.one(observed: 5.001), 0).isCleared && m(Self.one(observed: 5.001), 0).freshness == .stale)
        #expect(m(Self.one(observed: 60), 0).isCleared)                              // (the older rule's 60 seconds are not this one's)
        // the reset's own instant is past it
        #expect(!m(Self.one(resets: 30), 29.999).isCleared && m(Self.one(resets: 30), 30).isCleared)
        // fresh below the age, stale from it on
        #expect(m(Self.one(), 59.999).freshness == .fresh && m(Self.one(), 60).freshness == .stale)
        // nothing is fresh with no age allowed, an observation a little ahead included
        #expect(m(Self.one(observed: 3, maxAge: 0), 0).freshness == .stale)
    }

    @Test func staleKeepsItsNumberAndActsNoMore() {
        let m = Self.one().degraded(at: Self.at(61)).meters[0]
        #expect(m.used?.text == "97.50" && m.resetsAt == Self.at(3600) && m.level == .none && m.pace == nil && !m.blocks)
    }

    @Test func clearedKeepsItsPlaceOnly() {
        let m = Self.one(resets: 30).degraded(at: Self.at(31)).meters[0]
        #expect(m == Meter(id: "five_hour", used: nil, observedAt: Self.t0, freshness: .stale))
    }

    @Test func survivesAWildClock() {
        for d in [Date.distantPast, .distantFuture, Date(timeIntervalSinceReferenceDate: .infinity), Date(timeIntervalSinceReferenceDate: .nan)] {
            let m = Self.one().degraded(at: d).meters[0]
            #expect(m.freshness == .stale && !m.blocks)
        }
        #expect(Self.one().degraded(at: Date(timeIntervalSinceReferenceDate: .nan)).meters[0].isCleared)
    }

    static func random(_ g: inout Seeded) -> SurfaceSnapshot {
        let meters = (0..<Int.random(in: 0...4, using: &g)).map { i in
            Meter(id: "m\(i)", used: Bool.random(using: &g) ? ExactDecimal(Int.random(in: 0...100, using: &g)) : nil,
                  resetsAt: Bool.random(using: &g) ? at(.random(in: -100...400, using: &g)) : nil, observedAt: at(.random(in: -200...20, using: &g)),
                  freshness: Bool.random(using: &g) ? .fresh : .stale, level: [.none, .green, .amber, .red, .crimson].randomElement(using: &g)!,
                  pace: [nil, .ahead, .onPace, .spare].randomElement(using: &g)!, blocks: Bool.random(using: &g))
        }
        return SurfaceSnapshot(asOf: t0, maxAge: .random(in: 0...150, using: &g), meters: meters)
    }

    /// `b` says nothing `a` doesn't.
    static func onlyTakesAway(_ a: SurfaceSnapshot, _ b: SurfaceSnapshot) -> Bool {
        a.asOf == b.asOf && a.maxAge == b.maxAge && a.meters.map(\.id) == b.meters.map(\.id) && zip(a.meters, b.meters).allSatisfy { x, y in
            x.observedAt == y.observedAt && (y.used == nil || y.used?.text == x.used?.text) && (y.resetsAt == nil || y.resetsAt == x.resetsAt)
                && (y.freshness == .stale || x.freshness == .fresh) && (y.level == .none || y.level == x.level)
                && (y.pace == nil || y.pace == x.pace) && (!y.blocks || x.blocks)
        }
    }

    /// For any snapshot and any clock: it only takes away; done twice it is done; and as time goes on it takes away only more, the
    /// same whether it was asked in between or not.
    @Test func onlyEverTakesAway() {
        var g = Seeded(2)
        for _ in 0..<4000 {
            let s = Self.random(&g), a = Double.random(in: -60...500, using: &g), b = a + .random(in: 0...300, using: &g)
            let first = s.degraded(at: Self.at(a)), later = s.degraded(at: Self.at(b))
            #expect(Self.onlyTakesAway(s, first))
            #expect(first.degraded(at: Self.at(a)) == first)
            #expect(Self.onlyTakesAway(first, first.degraded(at: Self.at(b))) && Self.onlyTakesAway(first, first.degraded(at: Self.at(a - 200))))
            // (once every observation counts: before that, time brings a reading that was ahead of the clock into sight)
            if s.meters.allSatisfy({ $0.observedAt <= Self.at(a + 5) }) {
                #expect(Self.onlyTakesAway(first, later) && first.degraded(at: Self.at(b)) == later)
            }
        }
    }

    /// The same rule written the model's way, in whole seconds, gives the same answer.
    @Test func agreesWithTheModelsArithmetic() {
        var g = Seeded(3)
        for _ in 0..<4000 {
            let observed = Int.random(in: -120...20, using: &g), reset = Bool.random(using: &g) ? Int.random(in: -60...120, using: &g) : nil
            let now = Int.random(in: -30...120, using: &g), maxAge = Int.random(in: 0...90, using: &g)
            let m = Self.one(observed: Double(observed), resets: reset.map(Double.init), maxAge: Double(maxAge)).degraded(at: Self.at(Double(now))).meters[0]
            let counts = !(observed > now + 5) && !(reset.map { $0 <= now } ?? false)
            #expect(m.isCleared == !counts)
            if counts { #expect((m.freshness == .fresh) == (max(0, now - observed) < maxAge)) }
        }
    }

    @Test func savedShape() throws {
        let e = JSONEncoder(); e.outputFormatting = .sortedKeys; e.dateEncodingStrategy = .secondsSince1970
        let s = Self.one(), data = try e.encode(s), d = JSONDecoder()
        d.dateDecodingStrategy = .secondsSince1970
        #expect(try d.decode(SurfaceSnapshot.self, from: data) == s)
        let text = String(decoding: data, as: UTF8.self)
        #expect(text.contains(#""used":"97.50""#) && text.contains(#""level":"crimson""#) && text.contains(#""pace":"ahead""#))
    }
}
