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

    public init(_ value: Value) { stored = value }

    public var value: Value {
        get { stored }
        set {
            guard newValue != stored else { return }
            #if canImport(Combine)
            objectWillChange.send()
            #endif
            stored = newValue
            // (as they stood when the value changed: one that stops itself, or adds another, changes the next round)
            for id in watchers.keys.sorted() { watchers[id]?(newValue) }
        }
    }

    /// Asks to be told each new value, after it is set, until `stop` is given the number returned here.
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
