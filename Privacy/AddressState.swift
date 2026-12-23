// The app's blur setting as an observable value, and the reveal gate. No SwiftUI views here (AddressViews.swift has them);
// AppKit only for the notifications that end a reveal.

import AppKit
import Combine

/// Where an app keeps its "Blur addresses" setting, if it wants the module to write it back (optional: an app can just call
/// `apply(blur:)` whenever its setting changes and keep the storage entirely to itself). The module never reads a
/// UserDefaults key or a file of its own: two apps never share the setting.
@preconcurrency @MainActor
public protocol AddressBlurStore: AnyObject {
    var blurAddresses: Bool { get set }
}

/// Notification observers let go with whatever holds this.
final class Observers {
    private var tokens: [any NSObjectProtocol] = []

    /// `tell` is called on the main thread (where it may `MainActor.assumeIsolated`), while the notification is being posted.
    func add(_ name: Notification.Name, of object: AnyObject? = nil, _ tell: @escaping @Sendable (Notification) -> Void) {
        tokens.append(NotificationCenter.default.addObserver(forName: name, object: object, queue: .main, using: tell))
    }
    func removeAll() { tokens.forEach(NotificationCenter.default.removeObserver); tokens = [] }
    deinit { removeAll() }
}

/// The app's "Blur addresses" setting (on unless turned off), and the count of times a pointer was cut off. On: an address is its
/// stand-in, blurred, until it is revealed, and as words it is "hidden address". Off: it is drawn in full, and the words hold
/// it in full. Views read it as they are drawn, so a change reaches them at once (menus: the next time they open).
///
/// An app makes one and passes it to the views (their `privacy` parameter), or uses `shared`, which the views take when none is
/// passed.
@preconcurrency @MainActor
public final class AddressPrivacy: ObservableObject {
    /// The setting of an app that passes none of its own.
    public static let shared = AddressPrivacy()

    private let observers = Observers()

    public init(blur: Bool = true) {
        self.blur = blur
        // The pointer gets no exit while a menu is tracking, when the app loses focus or the user switches to another app,
        // when the window loses focus with the pointer where it was, when it closes, or when it is ordered out or covered
        // (a window that was not key posts none of the others): all of these end every reveal a click made (a peek, being
        // the app's own, is left alone).
        func end(_ name: Notification.Name) {
            observers.add(name) { [weak self] _ in MainActor.assumeIsolated { self?.endHover() } }
        }
        // A window whose occlusion state no longer holds .visible (ordered out, hidden, covered, on no screen). A window that
        // ignores the mouse (a tooltip) can hold no clicked address, so its coming and going ends nothing.
        observers.add(NSWindow.didChangeOcclusionStateNotification) { [weak self] note in
            // (which window, by its identity: the notification itself can't go to the main actor)
            let which = (note.object as AnyObject?).map(ObjectIdentifier.init)
            MainActor.assumeIsolated {
                if let w = NSApplication.shared.windows.first(where: { ObjectIdentifier($0) == which }), !w.ignoresMouseEvents,
                   !w.occlusionState.contains(.visible) { self?.endHover() }
            }
        }
        end(NSApplication.didResignActiveNotification)
        end(NSApplication.didHideNotification)
        end(NSWindow.didResignKeyNotification)
        end(NSWindow.didResignMainNotification)
        end(NSWindow.willCloseNotification)
        end(NSWindow.didMiniaturizeNotification)
        end(NSMenu.didBeginTrackingNotification)
    }

    /// Whether addresses are blurred.
    @Published public private(set) var blur: Bool

    /// Takes the setting as the app has it (as it starts, and whenever its setting changes). Nothing is written.
    public func apply(blur on: Bool) { if blur != on { blur = on } }

    /// An optional store: set it and `blur` is read from it now; `setBlur` then writes it back.
    public var store: AddressBlurStore? {
        didSet { if let s = store { apply(blur: s.blurAddresses) } }
    }
    /// The user changed the setting here: taken, and written to the store if there is one.
    public func setBlur(_ on: Bool) { apply(blur: on); store?.blurAddresses = on }

    /// Counts the times the pointer was cut off a shown address without a mouse-exit: a panel ordered out under the
    /// pointer (it gets no exit), a modal alert that took the pointer, a window covered, a menu that opened, the app
    /// deactivated, a window that closed. Views that show an address hide it when this changes (AddressRevealGate). The module
    /// also counts one for each of those it can see (see `init`); an app calls `endHover()` for any other.
    @Published public private(set) var hoverEnded = 0
    public func endHover() { hoverEnded += 1 }

    // MARK: the plain API on the shared setting

    public nonisolated static var standIn: String { AddressText.standIn }
    /// An address in running text now: "hidden address" while blurring, else in full.
    public static func words(_ address: String) -> String { AddressText.sentence(address: address, blur: shared.blur) }
    /// The text to draw for an address now: its own when `revealed` (or the blur is off), else the stand-in.
    public static func drawn(address: String, revealed: Bool = false) -> String {
        AddressText.drawn(address: address, revealed: revealed, blur: shared.blur)
    }
    /// The short name for a compact row now.
    public static func short(address: String, revealed: Bool = false) -> String {
        AddressText.short(address: address, revealed: revealed, blur: shared.blur)
    }
}

/// Whether an address has been shown, or something else asks for it (`peek`: a press-to-show key, say). What shows it is the
/// view's `RevealTrigger`: a click on it (`click`; the pointer's coming then only means the address can be clicked), or the
/// pointer coming onto it (`pointerCame`).
/// A shown address is hidden again by a second click, by the pointer leaving it (`pointerLeft`), and when the pointer is cut
/// off with no exit: SwiftUI's onHover reports only enters and exits, and a window hidden or covered under the pointer, a menu
/// tracking, a modal alert, a lost focus, send no exit, so the reveal also ends when `AddressPrivacy.hoverEnded` changes, and
/// stays ended until the address is clicked again, or the pointer comes onto it anew. A `peek` is the app's own, so none of
/// these leaves it.
public struct AddressRevealGate: Equatable, Sendable {
    private var shown = false
    private var seen: Int
    /// An outside reveal (a peek); the app sets and clears it.
    public var peek = false
    /// `seen`: the counter now (`AddressPrivacy.hoverEnded`).
    public init(seen: Int) { self.seen = seen }
    @preconcurrency @MainActor public init() { self.init(seen: AddressPrivacy.shared.hoverEnded) }
    /// The address is to be read: it has been shown, or a peek is on. (As of the last `sync`: a view that already knows
    /// the counter asks `isOn(at:)`, which is right in the same update as the reveal's end.)
    public var on: Bool { shown || peek }
    /// The same, for the counter's value now: a reveal that was cut off since the gate last saw the counter does not count,
    /// so a view that computes it in its body is never one update late.
    public func isOn(at counter: Int) -> Bool { peek || (shown && seen == counter) }
    /// A click on the address: shows it, or, when it is shown by a click now, hides it. (A click takes the counter as it is
    /// now, so an earlier cut-short reveal doesn't end the new one.)
    public mutating func click(counter: Int) {
        shown = !(shown && seen == counter)
        seen = counter
    }
    @preconcurrency @MainActor public mutating func click() { click(counter: AddressPrivacy.shared.hoverEnded) }
    /// The pointer came onto the address (for a view whose trigger is `.hover`): shows it. The counter is taken as it is now.
    public mutating func pointerCame(counter: Int) { shown = true; seen = counter }
    /// The pointer left the address: its reveal ends there and then.
    public mutating func pointerLeft() { shown = false }
    /// The counter's value now: a change ends a click's reveal.
    public mutating func sync(_ ended: Int) { if ended != seen { seen = ended; shown = false } }
    /// The view went away, or its text changed: the reveal ends there and then.
    public mutating func reset() { shown = false }
}
