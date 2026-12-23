// AddressLabel: an address on its own line in an alert's accessory view (an NSAlert's text can't blur): the stand-in
// blurred, the address sharp after a click on it. The pointer being on it shows nothing: it only makes the cursor a
// pointing hand, the one hint that it can be clicked. With the blur off it is plain text: no click handling, no cursor.
//
// Its frame is the stand-in's width, whatever the address and whatever the setting (a longer address is truncated while
// revealed). Its accessibility label is computed on each call ("hidden address" while blurred), and it follows a change of
// the app's setting (unless it was given a test override). A shown address is hidden again by a second click, when the
// pointer leaves the label, when the alert closes, its window loses focus, the app is deactivated or hidden, a menu starts
// tracking, or the label leaves its window; once hidden it stays hidden until it is clicked again.
//
// With `revealTrigger: .hover` the pointer coming onto the label shows it instead, and there is no click handling and no
// hand; it is hidden by the same things but the second click, and shown again only by the pointer coming onto it anew (never
// by a label appearing under a pointer that rests there).

import AppKit
import Combine

public final class AddressLabel: NSView {
    public let address: String
    /// A test override of the setting (nil: `privacy`'s).
    public let blur: Bool?
    public let revealTrigger: RevealTrigger
    private let privacy: AddressPrivacy
    /// It has been shown: drawn readable.
    public private(set) var revealed = false
    /// The pointer rests where it was cut off: it shows nothing until it has left.
    private var cut = true

    public static let font = NSFont.systemFont(ofSize: NSFont.systemFontSize)
    private let ink = AddressInk(font: AddressLabel.font)
    private let observers = Observers()
    private var setting: AnyCancellable?
    /// The frame holds the blur's reach on every side.
    public static var pad: CGFloat { AddressInk.blurPad }

    /// What the poll reads (swappable, for the checks: a stand-in for the screen, the key window, the app's state, the
    /// modal session and the pointer).
    public struct Surroundings {
        public var shown: @MainActor (NSWindow) -> Bool = { $0.isVisible }
        public var key: @MainActor (NSWindow) -> Bool = { $0.isKeyWindow }
        public var appActive: @MainActor () -> Bool = { NSApp.isActive }
        public var modalWindow: @MainActor () -> NSWindow? = { NSApp.modalWindow }
        public var pointer: @MainActor (NSWindow) -> NSPoint? = { $0.mouseLocationOutsideOfEventStream }
        public init() {}
    }
    public var surroundings = Surroundings()

    /// `privacy`: the app's own, or the shared one.
    public init(address: String, blur: Bool? = nil, revealTrigger: RevealTrigger = .click, privacy: AddressPrivacy = .shared) {
        self.address = address
        self.blur = blur
        self.revealTrigger = revealTrigger
        self.privacy = privacy
        let ink = AddressInk(font: Self.font)
        super.init(frame: NSRect(x: 0, y: 0, width: ink.room + 2 * Self.pad, height: ink.lineHeight + 2 * Self.pad))
        setAccessibilityElement(true)
        setAccessibilityRole(.staticText)
        // a live label follows the app's setting: drawn again at once (its label is computed on each call)
        if blur == nil {
            setting = privacy.$blur.sink { [weak self] on in
                guard let self else { return }
                if !on { self.reveal(false) }               // nothing left to show or hide: no reveal outlives the setting
                self.needsDisplay = true
                self.window?.invalidateCursorRects(for: self)
            }
        }
    }
    public required init?(coder: NSCoder) { fatalError("not from a nib") }

    public override var isFlipped: Bool { true }

    /// "hidden address" while blurred, the address when the blur is off (computed on each call, so a setting change reaches it).
    public override func accessibilityLabel() -> String? { AddressText.sentence(address: address, blur: blurred) }

    public override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self, userInfo: nil))
    }
    // The pointer coming shows nothing with a click as the trigger (a hint only: the pointing hand, below); its leaving hides.
    public override func mouseEntered(with e: NSEvent) { cut = false; follow(inWindow: e.locationInWindow) }
    public override func mouseExited(with e: NSEvent) { cut = false; reveal(false) }
    public func reveal(_ on: Bool) { guard on != revealed else { return }; revealed = on; needsDisplay = true }

    // A click on the label shows the address, a second one hides it. It is the label's own: nothing under it gets it (the
    // window doesn't move with it), and with the blur off it is plain text and passes it on. (An alert's buttons are other
    // views, so a click here never presses one.)
    private var takesClicks: Bool { blurred && revealTrigger == .click }
    public override var mouseDownCanMoveWindow: Bool { !takesClicks }
    public override func acceptsFirstMouse(for event: NSEvent?) -> Bool { takesClicks }
    public override func mouseDown(with e: NSEvent) { if !takesClicks { super.mouseDown(with: e) } }
    public override func mouseUp(with e: NSEvent) {
        guard takesClicks else { return super.mouseUp(with: e) }
        if bounds.contains(convert(e.locationInWindow, from: nil)) { click() }
    }
    /// A click on the label: shows the address, or hides it when it is shown. Nothing with the blur off, or when the pointer
    /// is what shows it.
    public func click() {
        guard takesClicks else { return }
        reveal(!revealed)
        if revealed { startPolling() }        // the shown address is hidden by the poll when the pointer is off the label
    }
    /// The pointing hand over the label while the address is hidden by the blur: the one hint that it can be clicked.
    public override func resetCursorRects() {
        super.resetCursorRects()
        if takesClicks { addCursorRect(bounds, cursor: .pointingHand) }
    }

    /// The reveal is cut off (focus lost, a menu opened, the alert closing): ended, and kept ended until a click, or until the
    /// pointer comes onto it anew.
    public func cutOff() { cut = true; reveal(false) }

    // A modal alert (NSAlert.runModal) gets no enter and exit from the tracking area above, so while the label is in a
    // window the pointer's place is also read every 50 ms, in every run loop mode (the modal one included): a shown address
    // is hidden as soon as the pointer is off the label, or its window is not on screen and key, or the app is not active
    // (a click comes as an ordinary mouse event in a modal session; the pointer coming, for `.hover`, is read here too). The poll
    // stops when the label leaves its window, when its window closes, or when another window takes over the modal session
    // (a hidden or deactivated app only pauses it). A click that shows the address starts it again if it had stopped.
    private var poll: Timer?
    /// Whether the poll is running.
    public var isPolling: Bool { poll?.isValid == true }
    public override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        stopPolling()
        observers.removeAll()
        cutOff()
        guard let w = window else { return }
        w.acceptsMouseMovedEvents = true
        for (name, object) in [(NSWindow.didResignKeyNotification, w as AnyObject?), (NSApplication.didResignActiveNotification, nil),
                               (NSApplication.didHideNotification, nil), (NSMenu.didBeginTrackingNotification, nil)] {
            observers.add(name, of: object) { [weak self] _ in MainActor.assumeIsolated { self?.cutOff() } }
        }
        observers.add(NSWindow.willCloseNotification, of: w) { [weak self] _ in
            MainActor.assumeIsolated { self?.cutOff(); self?.stopPolling() }
        }
        observers.add(NSWindow.didChangeOcclusionStateNotification, of: w) { [weak self] _ in
            MainActor.assumeIsolated {
                if let w = self?.window, !w.occlusionState.contains(.visible) { self?.cutOff() }   // ordered out, covered, off screen
            }
        }
        startPolling()
    }
    /// Starts the poll if it isn't running (a label put in a window, or a click that shows the address after the poll stopped:
    /// a taken-over modal session, a closed window). Needs a window.
    private func startPolling() {
        guard window != nil, !isPolling else { return }
        // (the run loop keeps the timer: it ends itself once the label has gone)
        let t = Timer(timeInterval: 0.05, repeats: true) { [weak self] timer in
            guard let self else { return timer.invalidate() }
            MainActor.assumeIsolated { self.tick() }
        }
        RunLoop.main.add(t, forMode: .common)
        poll = t
    }
    private func stopPolling() { poll?.invalidate(); poll = nil }

    /// One reading of the pointer (the timer's, and the checks').
    public func tick() {
        guard let w = window else { stopPolling(); return }
        if let m = surroundings.modalWindow(), m !== w { stopPolling(); cutOff(); return }        // another modal session took over
        let there = surroundings.shown(w) && surroundings.key(w) && surroundings.appActive()
        if there { follow(inWindow: surroundings.pointer(w)) } else { cutOff() }
    }

    /// The pointer at a point of the window (nil: it is nowhere): a shown address is hidden once the pointer is off the label
    /// (or nowhere). The pointer on it shows it only when that is the trigger, and it wasn't cut off there.
    public func follow(inWindow p: NSPoint?) {
        let inside = p.map { bounds.contains(convert($0, from: nil)) } ?? false
        if !inside { cut = false; reveal(false) } else if revealTrigger == .hover, blurred, !cut { reveal(true) }
    }

    /// Whether the address is blurred now: the override, or the app's setting.
    public var blurred: Bool { blur ?? privacy.blur }
    /// Drawn readable: it has been shown, or addresses are not blurred.
    public var sharp: Bool { revealed || !blurred }
    /// The text drawn now: the address while readable, else the stand-in (never any part of the address).
    public var drawnText: String { AddressText.drawn(address: address, revealed: sharp, blur: true) }

    public override func draw(_ dirty: NSRect) {
        // (the room is the stand-in's whatever the setting: a longer address is cut, as it is while revealed)
        ink.draw(address: address, readable: sharp, color: .labelColor, x: Self.pad, midY: bounds.midY)
    }
    public override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        ink.reset()
        needsDisplay = true
    }
}
