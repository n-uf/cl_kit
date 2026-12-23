// ProfileCore · pace: how far through its window a limit is, and whether the share used is ahead of that.

import Foundation

/// The pace of a usage limit: the share of its window that has passed against the share of the limit used. Pure values and
/// functions: the time comes in as `now`, every number as a parameter. The words are the one spelling both apps say.
@available(*, deprecated, message: "Computed by agent-usage-model in vNext; keep for 1-release migration")
public enum Pace {
    /// The 5-hour and the weekly windows: a limit's window runs from one reset to the next (never the calendar's week).
    public static let fiveHourWindow: TimeInterval = 5 * 3600
    public static let weeklyWindow: TimeInterval = 7 * 86400

    /// How much of a window ending at `resets` has gone at `now`, 0…100: the window's length minus the time left to the
    /// reset, as a share of the window. Clamped (a reset passed is 100, one farther than the window is 0); nil with no
    /// reset, a window that is not positive or not finite, or a date that makes the share not a number.
    public static func elapsed(_ resets: Date?, _ window: TimeInterval, now: Date) -> Double? {
        guard let resets, window > 0, window.isFinite else { return nil }
        let share = 1 - resets.timeIntervalSince(now) / window
        guard share.isFinite else { return nil }
        return min(max(share, 0), 1) * 100
    }

    /// Where the share used stands against the share of the window gone.
    public enum Verdict: Equatable, Hashable, Sendable {
        case ahead, onPace, spare

        /// "ahead of pace", "on pace", "room to spare".
        public var words: String {
            switch self {
            case .ahead: return "ahead of pace"
            case .onPace: return "on pace"
            case .spare: return "room to spare"
            }
        }
    }

    /// Points apart that still count as on pace.
    static let margin = 10.0

    /// Used minus gone: more than +10 points is `ahead`, less than −10 is `spare`, otherwise (exactly ±10 too) `onPace`.
    /// Both are 0…100; this is the bare comparison, `shown` says whether a chip appears at all.
    public static func verdict(used: Double, elapsed: Double) -> Verdict {
        let d = used - elapsed
        return d > margin ? .ahead : d < -margin ? .spare : .onPace
    }

    /// A pace is said only once this much (percent) of the window has gone: a window just begun says nothing.
    static let shownFrom = 1.0

    /// The pace to show, or nil: no number or no reset known (`used` or `elapsed` nil), an old number (`stale`), under 1% of
    /// the window gone, or a limit at 100% used (as a person reads it, rounded: the time to the reset is what matters then).
    public static func shown(used: Double?, elapsed: Double?, stale: Bool) -> Verdict? {
        guard !stale, let used, let elapsed, elapsed >= shownFrom, !LimitRules.isFull(used) else { return nil }
        return verdict(used: used, elapsed: elapsed)
    }

    /// "31% of the window gone": the share rounded to the nearest whole percent, held to 0…100 (a value that is not
    /// finite is 0).
    public static func gone(_ elapsed: Double) -> String {
        let share = elapsed.isFinite ? min(max(elapsed, 0), 100) : 0
        return "\(Int(share.rounded()))% of the window gone"
    }

    /// What a screen reader adds to a limit: `gone(elapsed)` and, only where the chip shows, ", " and its words
    /// ("41% of the window gone, on pace"). nil without a reset (`elapsed` nil) or for an old number.
    public static func spoken(used: Double?, elapsed: Double?, stale: Bool) -> String? {
        guard !stale, let elapsed else { return nil }
        guard let pace = shown(used: used, elapsed: elapsed, stale: stale) else { return gone(elapsed) }
        return gone(elapsed) + ", " + pace.words
    }
}
