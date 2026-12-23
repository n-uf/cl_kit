// ProfileCore · the limit rules this module's own values are worked out with, in one place and not public.
//
// From cl_kit 2.0 the rules belong to agent-usage-model, which gives a surface its numbers already worked out
// (SurfaceSnapshot, Surface.swift). The public calculators (Freshness, AtLimit, Pace, Credits.parse) are deprecated and stay
// for one release while the apps move over; they answer through these.

import Foundation

enum LimitRules {
    /// A limit's reset time that has passed.
    static func passed(_ resets: Date?, now: Date) -> Bool { resets.map { $0 <= now } ?? false }

    /// One limit as it may be shown now: once its reset time has passed it has no percent and no reset.
    static func current(_ percent: Double?, resets: Date?, now: Date) -> (percent: Double?, resets: Date?) {
        passed(resets, now: now) ? (nil, nil) : (percent, resets)
    }

    /// 100% as a person reads it (rounded).
    static func isFull(_ p: Double?) -> Bool { p.map { $0.rounded() >= 100 } ?? false }

    /// Full and not yet reset.
    static func holding(_ p: Double?, _ resets: Date?, now: Date) -> Bool { isFull(p) && (resets.map { $0 > now } ?? true) }

    /// Full and dated: its reset known and still ahead, however old the reading.
    static func datedFull(_ p: Double?, _ resets: Date?, now: Date) -> Bool { isFull(p) && (resets.map { $0 > now } ?? false) }

    /// The full limit that holds the profile back, or nil when nothing is full.
    static func blocker(fiveHour: Double?, fiveHourResets: Date?, weekly: Double?, weeklyResets: Date?, now: Date) -> FullLimit? {
        let five = holding(fiveHour, fiveHourResets, now: now), week = holding(weekly, weeklyResets, now: now)
        switch (five, week) {
        case (false, false): return nil
        case (true, false): return FullLimit(kind: .fiveHour, resets: fiveHourResets)
        case (false, true): return FullLimit(kind: .week, resets: weeklyResets)
        case (true, true):
            // the one that resets last; unknown counts as last, and the week wins a tie
            let fiveLater = (fiveHourResets ?? .distantFuture) > (weeklyResets ?? .distantFuture)
            return fiveLater ? FullLimit(kind: .fiveHour, resets: fiveHourResets, alsoFull: .week)
                             : FullLimit(kind: .week, resets: weeklyResets, alsoFull: .fiveHour)
        }
    }

    /// What holds the profile back now: the full limit (`blocker`), else a standing refusal (its `until` ahead, or not given:
    /// the caller lifts it), its window by what the numbers leave (HeldBack); nil when neither.
    static func heldBack(fiveHour: Double?, fiveHourResets: Date?, weekly: Double?, weeklyResets: Date?, refusal: Refusal?,
                         now: Date) -> HeldBack? {
        if let b = blocker(fiveHour: fiveHour, fiveHourResets: fiveHourResets, weekly: weekly, weeklyResets: weeklyResets, now: now) {
            return HeldBack(b)
        }
        guard let r = refusal, r.until.map({ $0 > now }) ?? true else { return nil }
        // the numbers as they count now (a passed reset's number is no one's); none of them is full here
        let five = current(fiveHour, resets: fiveHourResets, now: now).percent
        let week = current(weekly, resets: weeklyResets, now: now).percent
        let window: HeldBack.Window
        switch (five != nil, week != nil, r.on) {
        case (true, false, _): window = .week
        case (false, true, _): window = .fiveHour
        // both known (both below 100): which one refuses isn't known, whatever the refusal named
        case (true, true, _): window = .any
        // neither known: the window the refusal named, else not known
        case (false, false, .fiveHour): window = .fiveHour
        case (false, false, .week): window = .week
        case (false, false, .unknown): window = .any
        }
        return HeldBack(window: window, resets: r.until, refused: true)
    }
}
