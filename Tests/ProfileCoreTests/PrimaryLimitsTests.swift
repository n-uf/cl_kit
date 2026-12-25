import Foundation
import Testing
@testable import ProfileCore

@Suite struct PrimaryLimitsTests {
    typealias Limit = PrimaryLimits.Limit
    static let now = Date(timeIntervalSince1970: 1_800_000_000)

    static func limit(_ group: String, _ window: PrimaryLimits.Window, _ used: Double?, resets: TimeInterval? = 3600, active: Bool = true) -> Limit {
        Limit(group: group, window: window, usedPercent: used, resetsAt: resets.map { now + $0 }, isActive: active)
    }
    func project(_ limits: [Limit], _ selection: PrimaryLimits.Selection = .worstAcrossVisibleGroups, hidden: Set<String> = []) -> PrimaryLimits {
        PrimaryLimits.project(limits, selection: selection, hiddenGroups: hidden, now: Self.now)
    }

    /// Two groups of models, each with a pair: the five hours are worse in one, the week in the other.
    static let a5 = limit("group:a", .fiveHour, 20), aw = limit("group:a", .weekly, 95), b5 = limit("group:b", .fiveHour, 70), bw = limit("group:b", .weekly, 30)
    static let two = [a5, aw, b5, bw]

    @Test func oneGroupIsItself() {
        let five = Self.limit("all", .fiveHour, 10), week = Self.limit("all", .weekly, 20)
        #expect(project([week, five]) == PrimaryLimits(fiveHour: five, weekly: week))
        #expect(project([week]) == PrimaryLimits(weekly: week) && project([]) == PrimaryLimits())
        #expect(Limit(window: .weekly, usedPercent: 1).group == "all" && PrimaryLimits.Window(rawValue: "five_hour") == .fiveHour && PrimaryLimits.Window(rawValue: "weekly/model:x") == nil)
    }

    @Test func theWorstOfEachWindowByItself() {
        #expect(project(Self.two) == PrimaryLimits(fiveHour: Self.b5, weekly: Self.aw))
        #expect(PrimaryLimits.project(Self.two, now: Self.now) == project(Self.two), "the default")
    }

    @Test func aHiddenGroupIsLeftOut() {
        #expect(project(Self.two, hidden: ["group:a"]) == PrimaryLimits(fiveHour: Self.b5, weekly: Self.bw))
        #expect(project(Self.two, hidden: ["group:none"]) == project(Self.two))
        #expect(project(Self.two, hidden: ["group:a", "group:b"]) == PrimaryLimits())
    }

    @Test func aPinnedGroupIsShownAlone() {
        #expect(project(Self.two, .pinned(group: "group:a")) == PrimaryLimits(fiveHour: Self.a5, weekly: Self.aw))
        #expect(project(Self.two, .pinned(group: "group:b"), hidden: ["group:a"]) == PrimaryLimits(fiveHour: Self.b5, weekly: Self.bw))
        // the place it has no limit for isn't another group's
        #expect(project([Self.a5, Self.b5, Self.bw], .pinned(group: "group:a")) == PrimaryLimits(fiveHour: Self.a5))
        #expect(PrimaryLimits.Selection(pinnedGroup: "x") == .pinned(group: "x") && PrimaryLimits.Selection(pinnedGroup: nil) == .worstAcrossVisibleGroups)
    }

    @Test func aPinThatCantBeShownFallsBack() {
        #expect(project(Self.two, .pinned(group: "group:gone")) == project(Self.two))
        #expect(project(Self.two, .pinned(group: "group:a"), hidden: ["group:a"]) == PrimaryLimits(fiveHour: Self.b5, weekly: Self.bw), "hidden wins over the pin")
        #expect(project(Self.two, .pinned(group: "")) == project(Self.two))
    }

    @Test func aPassedResetHasNoNumber() {
        let over = Self.limit("group:a", .weekly, 100, resets: 0), ahead = Self.limit("group:a", .weekly, 100, resets: 0.001), low = Self.limit("group:b", .weekly, 3)
        #expect(project([over, low]).weekly == low && project([ahead, low]).weekly == ahead)
        // it keeps its place where nothing else can take it
        #expect(project([over]).weekly == Limit(group: "group:a", window: .weekly, usedPercent: nil))
        #expect(project([over, low], .pinned(group: "group:a")).weekly?.group == "group:a", "a pinned group is still there after its reset")
    }

    @Test func ties() {
        func week(_ g: String, _ used: Double?, _ resets: TimeInterval? = 3600, active: Bool = true) -> Limit { Self.limit(g, .weekly, used, resets: resets, active: active) }
        func first(_ x: Limit, _ y: Limit) -> Bool { project([x, y]).weekly == x && project([y, x]).weekly == x }
        #expect(first(week("b", 1), week("a", 0, nil, active: false)), "running before idle")
        #expect(first(week("b", nil), week("a", 0, nil, active: false)) && first(week("b", 0), week("a", nil)), "a number before none")
        #expect(first(week("b", 50, 60), week("a", 50, 61)) && first(week("b", 50, 60), week("a", 50, nil)), "the sooner reset")
        #expect(first(week("a", 50), week("b", 50)), "then the group's id")
        #expect(first(week("b", 1), week("a", 0, 0)) && first(week("b", 0, nil, active: false), week("a", 99, -1)), "a passed one last")
        #expect(project([week("a", .nan)]).weekly?.usedPercent == nil && first(week("b", 1), week("a", nil)))
    }

    /// Whatever the limits and their order: no visible running limit is worse than the one shown, and a pin shows nothing else.
    @Test func nothingWorseIsHidden() {
        var g = Seeded(11)
        let groups = ["group:a", "group:b", "group:c", "all"]
        for _ in 0..<3000 {
            let limits = groups.flatMap { group in PrimaryLimits.Window.allCases.compactMap { w -> Limit? in
                Int.random(in: 0..<5, using: &g) == 0 ? nil : Self.limit(group, w, Bool.random(using: &g) ? Double(Int.random(in: 0...5, using: &g) * 20) : nil,
                                                                        resets: [nil, -1, 0, 60, 120].randomElement(using: &g)!, active: Bool.random(using: &g))
            } }
            let hidden = Set(groups.filter { _ in Int.random(in: 0..<3, using: &g) == 0 }), pin = groups.randomElement(using: &g)!
            let selection: PrimaryLimits.Selection = Bool.random(using: &g) ? .pinned(group: pin) : .worstAcrossVisibleGroups
            let shown = project(limits, selection, hidden: hidden), visible = limits.filter { !hidden.contains($0.group) }
            #expect(shown == project(limits.shuffled(using: &g), selection, hidden: hidden), "the order doesn't count")
            let pinned = selection == .pinned(group: pin) && visible.contains { $0.group == pin }
            for (window, one) in [(PrimaryLimits.Window.fiveHour, shown.fiveHour), (.weekly, shown.weekly)] {
                let pool = visible.filter { $0.window == window && (!pinned || $0.group == pin) }
                #expect((one == nil) == pool.isEmpty)
                guard let one else { continue }
                #expect(one.window == window && !hidden.contains(one.group) && (!pinned || one.group == pin))
                let worst = pool.filter { $0.isActive && ($0.resetsAt.map { $0 > Self.now } ?? true) }.compactMap(\.usedPercent).max()
                if let worst { #expect(one.usedPercent == worst && one.isActive) }
            }
        }
    }
}
