// ProfileCore · the feed: one live value for a screen, telling its watchers only when the value really changed.
//
// On Apple's systems it is an ObservableObject (SwiftUI observes it); elsewhere `onChange` alone. Combine is the one import
// beside Foundation here, and only where it exists.

import Foundation
#if canImport(Combine)
import Combine
#endif

/// The app owns the feed and sets `value` where its own triggers are (a timer, a notice, a file watch); a screen reads it.
/// Setting a value equal to the current one tells nobody, so a refresh that finds no change redraws nothing.
@MainActor
public final class Feed<Value: Equatable> {
    private var stored: Value
    private var watchers: [Int: (Value) -> Void] = [:]
    private var nextID = 0
    /// How often the value has changed.
    private var changes = 0

    public init(_ value: Value) { stored = value }

    public var value: Value {
        get { stored }
        set {
            guard newValue != stored else { return }
            #if canImport(Combine)
            objectWillChange.send()
            #endif
            stored = newValue
            changes &+= 1
            let round = changes
            // (as they stood when the value changed: one that stops itself, or adds another, changes the next round)
            for id in watchers.keys.sorted() {
                watchers[id]?(newValue)
                // one of them set another value: everyone has been told that one by now, and this one is old
                guard changes == round else { return }
            }
        }
    }

    /// Asks to be told each new value, after it is set, until `stop` is given the number returned here. A watcher may set another
    /// value: those told after it hear only the newer one, never an older one last.
    public func onChange(_ tell: @escaping (Value) -> Void) -> Int {
        nextID += 1
        watchers[nextID] = tell
        return nextID
    }

    public func stop(_ id: Int) { watchers[id] = nil }
}

#if canImport(Combine)
extension Feed: ObservableObject {}
#endif
