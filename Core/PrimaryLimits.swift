// ProfileCore · the two limits a small surface has room for, out of all of a profile's.
//
// Some products have one 5-hour and one weekly limit, some have a pair for each group of models. A surface with two places
// shows the worst of each over the groups the person sees, so that it never hides a wall in a group it has no room for; or, when
// the person pinned a group, that group's own two. Groups are opaque ids: no product is named or treated apart.

import Foundation

public struct PrimaryLimits: Equatable, Sendable {
    /// Its words are the contract's window ids (and `SurfaceSnapshot.Meter`'s).
    public enum Window: String, Codable, Sendable, CaseIterable { case fiveHour = "five_hour", weekly }

    /// One of a profile's own limits. A limit of a single model is none of these: leave it out.
    public struct Limit: Equatable, Sendable {
        /// The id of the group of models it covers ("all" where a product has one group).
        public var group: String
        public var window: Window
        public var usedPercent: Double?
        public var resetsAt: Date?
        /// Its period runs; false: idle, nothing used since the last reset.
        public var isActive: Bool

        public init(group: String = "all", window: Window, usedPercent: Double?, resetsAt: Date? = nil, isActive: Bool = true) {
            self.group = group; self.window = window; self.usedPercent = usedPercent; self.resetsAt = resetsAt; self.isActive = isActive
        }
    }

    public enum Selection: Equatable, Sendable {
        /// Each place by itself: the worst limit of its window over the groups that aren't hidden.
        case worstAcrossVisibleGroups
        /// Both places are this group's, one it has no limit for stays empty. A group that is hidden or no longer there can't be
        /// shown: then as `worstAcrossVisibleGroups`.
        case pinned(group: String)

        /// From a saved setting: nil is no pin.
        public init(pinnedGroup: String?) { self = pinnedGroup.map { .pinned(group: $0) } ?? .worstAcrossVisibleGroups }
    }

    public var fiveHour: Limit?
    public var weekly: Limit?

    public init(fiveHour: Limit? = nil, weekly: Limit? = nil) { self.fiveHour = fiveHour; self.weekly = weekly }

    /// The two limits to show at `now`. One whose reset has passed keeps its place without a number, and only when no other limit
    /// could take it. The answer doesn't depend on the order of `limits`.
    public static func project(_ limits: [Limit], selection: Selection = .worstAcrossVisibleGroups, hiddenGroups: Set<String> = [],
                               now: Date = Date()) -> PrimaryLimits {
        var shown = limits.filter { !hiddenGroups.contains($0.group) }
        if case .pinned(let group) = selection, shown.contains(where: { $0.group == group }) { shown.removeAll { $0.group != group } }
        func worst(_ window: Window) -> Limit? { shown.filter { $0.window == window }.map { Candidate($0, now: now) }.min { $0.isWorse(than: $1) }?.limit }
        return PrimaryLimits(fiveHour: worst(.fiveHour), weekly: worst(.weekly))
    }

    /// A limit as it stands now, and its place among the others.
    private struct Candidate {
        var limit: Limit
        /// Running, then idle, then over.
        let rank: Int
        let used: Double, resets: Date

        init(_ l: Limit, now: Date) {
            let passed = LimitRules.passed(l.resetsAt, now: now)
            limit = l
            if passed { limit.usedPercent = nil; limit.resetsAt = nil }
            if limit.usedPercent?.isNaN == true { limit.usedPercent = nil }
            rank = passed ? 2 : l.isActive ? 0 : 1
            used = limit.usedPercent ?? -.infinity; resets = limit.resetsAt ?? .distantFuture
        }

        /// The more used; of two alike the one that resets sooner (an unknown reset counts as last), then by the group's id.
        func isWorse(than o: Candidate) -> Bool {
            if rank != o.rank { return rank < o.rank }
            if used != o.used { return used > o.used }
            if resets != o.resets { return resets < o.resets }
            return limit.group < o.limit.group
        }
    }
}
