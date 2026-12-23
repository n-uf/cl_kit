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
