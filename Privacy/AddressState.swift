// The app's blur setting as an observable value, and the reveal gate. No SwiftUI views here (AddressViews.swift has them);
// AppKit only for the notifications that end a reveal.

import AppKit
import Combine

/// Where an app keeps its "Blur addresses" setting, if it wants the module to write it back (optional: an app can just call
/// `apply(blur:)` whenever its setting changes and keep the storage entirely to itself). The module never reads a
/// UserDefaults key or a file of its own: two apps never share the setting.
public protocol AddressBlurStore: AnyObject {
    var blurAddresses: Bool { get set }
}

/// The app's "Blur addresses" setting (on unless turned off), and the count of times a pointer was cut off. On: an address is its
/// stand-in, blurred, until it is revealed, and as words it is "hidden address". Off: it is drawn in full, and the words hold
/// it in full. Views read it as they are drawn, so a change reaches them at once (menus: the next time they open).
public final class AddressPrivacy: ObservableObject {
    /// The app's one setting.
    public static let shared = AddressPrivacy()

    private var observers: [NSObjectProtocol] = []

    public init(blur: Bool = true) {
        self.blur = blur
        // The pointer gets no exit while a menu is tracking, when the app loses focus or the user switches to another app,
        // when the window loses focus with the pointer where it was, when it closes, or when it is ordered out or covered
        // (a window that was not key posts none of the others): all of these end every reveal a click made (a peek, being
        // the app's own, is left alone).
        let nc = NotificationCenter.default
        func end(_ name: Notification.Name) {
            observers.append(nc.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in self?.endHover() })
        }
        // A window whose occlusion state no longer holds .visible (ordered out, hidden, covered, on no screen). A window that
        // ignores the mouse (a tooltip) can hold no clicked address, so its coming and going ends nothing.
        observers.append(nc.addObserver(forName: NSWindow.didChangeOcclusionStateNotification, object: nil, queue: .main) { [weak self] note in
            if let w = note.object as? NSWindow, !w.ignoresMouseEvents, !w.occlusionState.contains(.visible) { self?.endHover() }
        })
        end(NSApplication.didResignActiveNotification)
        end(NSApplication.didHideNotification)
        end(NSWindow.didResignKeyNotification)
        end(NSWindow.didResignMainNotification)
        end(NSWindow.willCloseNotification)
        end(NSWindow.didMiniaturizeNotification)
        end(NSMenu.didBeginTrackingNotification)
    }
    deinit { observers.forEach(NotificationCenter.default.removeObserver) }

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

    /// Counts the times the pointer was cut off a clicked address without a mouse-exit: a panel ordered out under the
    /// pointer (it gets no exit), a modal alert that took the pointer, a window covered, a menu that opened, the app
    /// deactivated, a window that closed. Views that show an address on a click hide it when this changes (AddressRevealGate). The module
    /// also counts one for each of those it can see (see `init`); an app calls `endHover()` for any other.
    @Published public private(set) var hoverEnded = 0
    public func endHover() { hoverEnded += 1 }

    // MARK: the plain API on the shared setting

    public static var standIn: String { AddressText.standIn }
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

/// Whether a click has shown an address, or something else asks for it (`peek`: a press-to-show key, say). A hidden address
/// is shown by a CLICK on it, never by the pointer being on it: the pointer's coming only means the address can be clicked.
/// A shown address is hidden again by a second click, by the pointer leaving it (`pointerLeft`), and when the pointer is cut
/// off with no exit: SwiftUI's onHover reports only enters and exits, and a window hidden or covered under the pointer, a menu
/// tracking, a modal alert, a lost focus, send no exit, so the reveal also ends when `AddressPrivacy.hoverEnded` changes, and
/// stays ended until the address is clicked again. A `peek` is the app's own, so none of these leaves it.
public struct AddressRevealGate: Equatable {
    private var shown = false
    private var seen: Int
    /// An outside reveal (a peek); the app sets and clears it.
    public var peek = false
    public init(seen: Int = AddressPrivacy.shared.hoverEnded) { self.seen = seen }
    /// The address is to be read: a click has shown it, or a peek is on. (As of the last `sync`: a view that already knows
    /// the counter asks `isOn(at:)`, which is right in the same update as the reveal's end.)
    public var on: Bool { shown || peek }
    /// The same, for the counter's value now: a reveal that was cut off since the gate last saw the counter does not count,
    /// so a view that computes it in its body is never one update late.
    public func isOn(at counter: Int) -> Bool { peek || (shown && seen == counter) }
    /// A click on the address: shows it, or, when it is shown by a click now, hides it. (A click takes the counter as it is
    /// now, so an earlier cut-short reveal doesn't end the new one.)
    public mutating func click(counter: Int = AddressPrivacy.shared.hoverEnded) {
        shown = !(shown && seen == counter)
        seen = counter
    }
    /// The pointer left the address: a click's reveal ends there and then.
    public mutating func pointerLeft() { shown = false }
    /// The counter's value now: a change ends a click's reveal.
    public mutating func sync(_ ended: Int) { if ended != seen { seen = ended; shown = false } }
    /// The view went away, or its text changed: the reveal ends there and then.
    public mutating func reset() { shown = false }
}
