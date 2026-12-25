// ProfileCore · how old a limit's number may be before a surface says so: one ladder for every app.
//
// Under 15 minutes a number is fresh; from 15 to 30 it still counts, with a cue that it is ageing; from 30 minutes on it is
// stale. A limit read as full stays true until it resets, however long ago it was read: nothing but the reset can lower it.
//
// The borders are agent-usage-model's: `age < maxAge` strictly, another clock believed at most 5 seconds ahead, a reset's own
// instant already past it. What a number means (its level, its pace, what blocks a seat) stays the model's to say.

import Foundation

public struct FreshnessPolicy: Equatable, Sendable {
    public enum Stage: String, Codable, Sendable {
        case fresh
        /// It counts still, and a surface shows that it is getting old.
        case aging
        /// Only the last known number.
        case stale
        /// Full, and its reset is known and still ahead: it counts until then, whatever its age.
        case held

        /// The number stands for now, not only for when it was read.
        public var counts: Bool { self != .stale }
    }

    /// From this age on (seconds) a number is `aging`.
    public var agingAfter: TimeInterval
    /// From this age on it is `stale`. Below `agingAfter`, nothing is ever `aging`.
    public var maxAge: TimeInterval
    /// How far ahead of this clock another's may be.
    public var clockSkew: TimeInterval

    public init(agingAfter: TimeInterval = 15 * 60, maxAge: TimeInterval = 30 * 60, clockSkew: TimeInterval = SurfaceSnapshot.clockSkew) {
        self.agingAfter = agingAfter; self.maxAge = maxAge; self.clockSkew = clockSkew
    }

    /// The one every app uses.
    public static let standard = FreshnessPolicy()

    /// A reading by its age alone. nil: it doesn't count at all (never read, or dated further ahead than a clock may be).
    public func stage(observedAt: Date?, now: Date = Date()) -> Stage? {
        guard let observedAt else { return nil }
        let age = now.timeIntervalSince(observedAt)
        // (written so that a date that isn't a number doesn't count)
        guard age >= -clockSkew else { return nil }
        let a = max(age, 0)
        return a < maxAge ? (a < agingAfter ? .fresh : .aging) : .stale
    }

    /// One limit's number. nil: there is none to show; besides the above, its reset has passed. Full is 100% as a person reads it
    /// (rounded); a full limit whose reset nobody knows isn't held, and ages like any other.
    public func stage(usedPercent: Double?, resetsAt: Date?, observedAt: Date?, now: Date = Date()) -> Stage? {
        guard let byAge = stage(observedAt: observedAt, now: now), !LimitRules.passed(resetsAt, now: now) else { return nil }
        return LimitRules.datedFull(usedPercent, resetsAt, now: now) ? .held : byAge
    }
}
