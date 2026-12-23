// ProfileCore · the surface snapshot: what a surface with no usage engine of its own (a widget, an icon's badge) draws, worked
// out once by agent-usage-model and only ever aged here.
//
// A surface may draw a snapshot long after it was made. `degraded(at:)` is the one rule it applies first, and it only takes
// away: it never raises a freshness, works out a level or fills a number in. It is agent-usage-model's own rule for the same
// record at a later time (contract/v2, "The rules"):
// - an observation more than 5 seconds ahead of the reader's clock doesn't count;
// - a limit whose reset has passed (the reset's own instant included) doesn't count;
// - a value is fresh while its age is below `maxAge`, else stale. A stale one keeps its number, but says no pace, no level,
//   and never holds the profile back.
// Where the model leaves a meter out, a surface keeps its place (`isCleared`: its name, no number), so nothing moves.
// A running meter whose reset nobody knows (the model's `displayOnly`) has its own, shorter life there: an app puts none in a
// snapshot.

import Foundation

public struct SurfaceSnapshot: Codable, Equatable, Sendable {
    /// How far ahead of this clock another's may be, in seconds (agent-usage-model's CLOCK_SKEW_SECS).
    public static let clockSkew: TimeInterval = 5

    public enum Freshness: String, Codable, Sendable { case fresh, stale }
    /// The pace, as the model gave it.
    public enum Pace: String, Codable, Sendable { case ahead, onPace, spare }

    /// One limit, as the model gave it.
    public struct Meter: Codable, Equatable, Sendable, Identifiable {
        /// Its place on the surface ("five_hour", "weekly", "weekly/model:…").
        public var id: String
        /// The share used, in percent, as it was written; nil: not known, or cleared.
        public var used: ExactDecimal?
        public var resetsAt: Date?
        public var observedAt: Date
        public var freshness: Freshness
        public var level: Level
        public var pace: Pace?
        /// This limit holds the profile back now.
        public var blocks: Bool

        public init(id: String, used: ExactDecimal?, resetsAt: Date? = nil, observedAt: Date, freshness: Freshness = .fresh,
                    level: Level = .none, pace: Pace? = nil, blocks: Bool = false) {
            self.id = id; self.used = used; self.resetsAt = resetsAt; self.observedAt = observedAt
            self.freshness = freshness; self.level = level; self.pace = pace; self.blocks = blocks
        }

        /// It has no number to draw.
        public var isCleared: Bool { used == nil }
    }

    /// When the model worked it out.
    public var asOf: Date
    /// A value this old (seconds) is stale.
    public var maxAge: TimeInterval
    public var meters: [Meter]

    public init(asOf: Date, maxAge: TimeInterval, meters: [Meter]) { self.asOf = asOf; self.maxAge = maxAge; self.meters = meters }

    /// The snapshot as it may be drawn at `now`. Always asked of the snapshot as it was saved; asked of an answer of its own, it
    /// can only take more away.
    public func degraded(at now: Date) -> SurfaceSnapshot {
        var s = self
        for i in s.meters.indices {
            let m = s.meters[i], age = now.timeIntervalSince(m.observedAt)
            // (written so that a date that isn't a number clears the meter rather than keeping it)
            let counts = age >= -Self.clockSkew && (m.resetsAt.map { $0 > now } ?? true)
            if !counts { s.meters[i].used = nil; s.meters[i].resetsAt = nil }
            if !counts || !(max(age, 0) < maxAge) {
                s.meters[i].freshness = .stale; s.meters[i].level = .none; s.meters[i].pace = nil; s.meters[i].blocks = false
            }
        }
        return s
    }
}
