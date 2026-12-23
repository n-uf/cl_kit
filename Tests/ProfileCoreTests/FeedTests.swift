import Testing
@testable import ProfileCore
#if canImport(Combine)
import Combine
#endif

@MainActor @Suite struct FeedTests {
    @Test func tellsOnlyWhatChanged() {
        let f = Feed(1)
        var told: [Int] = []
        let id = f.onChange { told.append($0) }
        f.value = 1; f.value = 2; f.value = 2; f.value = 3
        #expect(told == [2, 3] && f.value == 3)
        f.stop(id); f.value = 4
        #expect(told == [2, 3] && f.value == 4)
    }

    @Test func aWatcherMayStopItself() {
        let f = Feed("a")
        var told = 0, id = 0
        id = f.onChange { _ in told += 1; f.stop(id) }
        f.value = "b"; f.value = "c"
        #expect(told == 1)
    }

    /// A watcher that sets another value: whoever comes after it hears the new one once, never the old one after it.
    @Test func aWatcherMaySetAnotherValue() {
        let f = Feed(0)
        var before: [Int] = [], after: [Int] = []
        _ = f.onChange { before.append($0) }
        _ = f.onChange { if $0 > 10 { f.value = 10 } }
        _ = f.onChange { after.append($0) }
        f.value = 5; f.value = 50; f.value = 7
        #expect(before == [5, 50, 10, 7] && after == [5, 10, 7] && f.value == 7)
    }

    /// Whatever the watchers set, and however deep: each hears the values in the order they were set, and the one that stayed last.
    @Test func nobodyHearsAnOldValueLast() {
        for _ in 0..<300 {
            let f = Feed(0), n = Int.random(in: 2...6)
            var told = [[Int]](repeating: [], count: n), next = 0, sets = Int.random(in: 1...20)
            func set() { next += 1; f.value = next }
            for i in 0..<n {
                _ = f.onChange { v in
                    told[i].append(v)
                    if sets > 0, Int.random(in: 0..<3) == 0 { sets -= 1; set() }
                }
            }
            for _ in 0..<5 { set() }
            for t in told { #expect(t == t.sorted() && Set(t).count == t.count && t.last == next, "\(told)") }
        }
    }

    #if canImport(Combine)
    @Test func isAnObservableObject() {
        let f = Feed([1])
        var sent = 0
        let c = f.objectWillChange.sink { sent += 1 }
        f.value = [1]; f.value = [1, 2]
        #expect(sent == 1)
        c.cancel()
    }
    #endif
}
