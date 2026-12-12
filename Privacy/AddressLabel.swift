// AddressLabel: an address on its own line in an alert's accessory view (an NSAlert's text can't blur): the stand-in
// blurred, the address sharp after a click on it. The pointer being on it shows nothing: it only makes the cursor a
// pointing hand, the one hint that it can be clicked. With the blur off it is plain text: no click handling, no cursor.
//
// Its frame is the stand-in's width, whatever the address and whatever the setting (a longer address is truncated while
// revealed). Its accessibility label is computed on each call ("hidden address" while blurred), and it follows a change of
// the app's setting (unless it was given a test override). A shown address is hidden again by a second click, when the
// pointer leaves the label, when the alert closes, its window loses focus, the app is deactivated or hidden, a menu starts
// tracking, or the label leaves its window; once hidden it stays hidden until it is clicked again.

import AppKit
import Combine

public final class AddressLabel: NSView {
    public let address: String
    /// A test override of the setting (nil: the app's, AddressPrivacy.shared).
    public let blur: Bool?
    /// A click has shown it: drawn readable.
    public private(set) var revealed = false

    public static let font = NSFont.systemFont(ofSize: NSFont.systemFontSize)
    private let ink = AddressInk(font: AddressLabel.font)
    private var observers: [NSObjectProtocol] = []
    private var setting: AnyCancellable?
    /// The frame holds the blur's reach on every side.
    public static var pad: CGFloat { AddressInk.blurPad }

    /// What the poll reads (swappable, for the checks: a stand-in for the screen, the key window, the app's state, the
    /// modal session and the pointer).
    public struct Surroundings {
        public var shown: (NSWindow) -> Bool = { $0.isVisible }
        public var key: (NSWindow) -> Bool = { $0.isKeyWindow }
        public var appActive: () -> Bool = { NSApp.isActive }
        public var modalWindow: () -> NSWindow? = { NSApp.modalWindow }
        public var pointer: (NSWindow) -> NSPoint? = { $0.mouseLocationOutsideOfEventStream }
        public init() {}
    }
    public var surroundings = Surroundings()

    public init(address: String, blur: Bool? = nil) {
        self.address = address
        self.blur = blur
        let ink = AddressInk(font: Self.font)
        super.init(frame: NSRect(x: 0, y: 0, width: ink.room + 2 * Self.pad, height: ink.lineHeight + 2 * Self.pad))
        setAccessibilityElement(true)
        setAccessibilityRole(.staticText)
        // a live label follows the app's setting: drawn again at once (its label is computed on each call)
        if blur == nil {
            setting = AddressPrivacy.shared.$blur.sink { [weak self] on in
                guard let self else { return }
                if !on { self.reveal(false) }               // nothing left to show or hide: no reveal outlives the setting
                self.needsDisplay = true
                self.window?.invalidateCursorRects(for: self)
            }
        }
    }
    public required init?(coder: NSCoder) { fatalError("not from a nib") }
    deinit { observers.forEach(NotificationCenter.default.removeObserver); poll?.invalidate() }

    public override var isFlipped: Bool { true }

    /// "hidden address" while blurred, the address when the blur is off (computed on each call, so a setting change reaches it).
    public override func accessibilityLabel() -> String? { AddressText.sentence(address: address, blur: blurred) }

    public override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self, userInfo: nil))
    }
    // The pointer coming shows nothing (a hint only: the pointing hand, below); the pointer leaving hides.
    public override func mouseExited(with e: NSEvent) { reveal(false) }
    public func reveal(_ on: Bool) { guard on != revealed else { return }; revealed = on; needsDisplay = true }

    // A click on the label shows the address, a second one hides it. It is the label's own: nothing under it gets it (the
    // window doesn't move with it), and with the blur off it is plain text and passes it on. (An alert's buttons are other
    // views, so a click here never presses one.)
    public override var mouseDownCanMoveWindow: Bool { !blurred }
    public override func acceptsFirstMouse(for event: NSEvent?) -> Bool { blurred }
    public override func mouseDown(with e: NSEvent) { if !blurred { super.mouseDown(with: e) } }
    public override func mouseUp(with e: NSEvent) {
        guard blurred else { return super.mouseUp(with: e) }
        if bounds.contains(convert(e.locationInWindow, from: nil)) { click() }
    }
    /// A click on the label: shows the address, or hides it when it is shown. Nothing with the blur off.
    public func click() {
        guard blurred else { return }
        reveal(!revealed)
        if revealed { startPolling() }        // the shown address is hidden by the poll when the pointer is off the label
    }
    /// The pointing hand over the label while the address is hidden by the blur: the one hint that it can be clicked.
    public override func resetCursorRects() {
        super.resetCursorRects()
        if blurred { addCursorRect(bounds, cursor: .pointingHand) }
    }

    /// The reveal is cut off (focus lost, a menu opened, the alert closing): ended, and kept ended until a click.
    public func cutOff() { reveal(false) }

    // A modal alert (NSAlert.runModal) gets no enter and exit from the tracking area above, so while the label is in a
    // window the pointer's place is also read every 50 ms, in every run loop mode (the modal one included): a shown address
    // is hidden as soon as the pointer is off the label, or its window is not on screen and key, or the app is not active
    // (a click is the only thing that shows it, and it comes as an ordinary mouse event in a modal session). The poll
    // stops when the label leaves its window, when its window closes, or when another window takes over the modal session
    // (a hidden or deactivated app only pauses it). A click that shows the address starts it again if it had stopped.
    private var poll: Timer?
    /// Whether the poll is running.
    public var isPolling: Bool { poll?.isValid == true }
    public override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        stopPolling()
        observers.forEach(NotificationCenter.default.removeObserver); observers = []
        guard let w = window else { cutOff(); return }
        w.acceptsMouseMovedEvents = true
        let nc = NotificationCenter.default
        for (name, object) in [(NSWindow.didResignKeyNotification, w as AnyObject?), (NSApplication.didResignActiveNotification, nil),
                               (NSApplication.didHideNotification, nil), (NSMenu.didBeginTrackingNotification, nil)] {
            observers.append(nc.addObserver(forName: name, object: object, queue: .main) { [weak self] _ in self?.cutOff() })
        }
        observers.append(nc.addObserver(forName: NSWindow.willCloseNotification, object: w, queue: .main) { [weak self] _ in
            self?.cutOff(); self?.stopPolling()
        })
        observers.append(nc.addObserver(forName: NSWindow.didChangeOcclusionStateNotification, object: w, queue: .main) { [weak self] _ in
            if let w = self?.window, !w.occlusionState.contains(.visible) { self?.cutOff() }       // ordered out, covered, off screen
        })
        startPolling()
    }
    /// Starts the poll if it isn't running (a label put in a window, or a click that shows the address after the poll stopped:
    /// a taken-over modal session, a closed window). Needs a window.
    private func startPolling() {
        guard window != nil, !isPolling else { return }
        let t = Timer(timeInterval: 0.05, repeats: true) { [weak self] _ in self?.tick() }
        RunLoop.main.add(t, forMode: .common)
        poll = t
    }
    private func stopPolling() { poll?.invalidate(); poll = nil }

    /// One reading of the pointer (the timer's, and the checks').
    public func tick() {
        guard let w = window else { stopPolling(); return }
        if let m = surroundings.modalWindow(), m !== w { stopPolling(); cutOff(); return }        // another modal session took over
        let there = surroundings.shown(w) && surroundings.key(w) && surroundings.appActive()
        follow(inWindow: there ? surroundings.pointer(w) : nil)
    }

    /// The pointer at a point of the window (nil: it is nowhere): a shown address is hidden once the pointer is off the label
    /// (or nowhere). The pointer being on it shows nothing: only a click does.
    public func follow(inWindow p: NSPoint?) {
        let inside = p.map { bounds.contains(convert($0, from: nil)) } ?? false
        if !inside { reveal(false) }
    }

    /// Whether the address is blurred now: the override, or the app's setting.
    public var blurred: Bool { blur ?? AddressPrivacy.shared.blur }
    /// Drawn readable: a click has shown it, or addresses are not blurred.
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
