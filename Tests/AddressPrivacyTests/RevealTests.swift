import AppKit
import Testing
@testable import AddressPrivacy

@MainActor @Suite struct RevealTests {
    static let address = "zed.sample@example.com"

    @Test func theGateByEachTrigger() {
        var g = AddressRevealGate(seen: 0)
        g.pointerCame(counter: 0)
        #expect(g.on && g.isOn(at: 0) && !g.isOn(at: 1), "cut off: over at once")
        g.sync(1); #expect(!g.on)
        g.pointerCame(counter: 1); #expect(g.isOn(at: 1))
        g.pointerLeft(); #expect(!g.isOn(at: 1))
        g.click(counter: 1); #expect(g.isOn(at: 1))
        g.click(counter: 1); #expect(!g.isOn(at: 1))
    }

    /// A label in a window far off the screen, its surroundings the test's.
    @MainActor private final class Bench {
        let privacy = AddressPrivacy(blur: true), label: AddressLabel, window: NSWindow
        var there = true, pointer: NSPoint? = nil
        init(_ trigger: RevealTrigger) {
            label = AddressLabel(address: RevealTests.address, revealTrigger: trigger, privacy: privacy)
            window = NSWindow(contentRect: NSRect(x: -20000, y: -20000, width: 400, height: 100), styleMask: .borderless, backing: .buffered, defer: true)
            label.surroundings.shown = { [unowned self] _ in self.there }
            label.surroundings.key = { _ in true }; label.surroundings.appActive = { true }; label.surroundings.modalWindow = { nil }
            label.surroundings.pointer = { [unowned self] _ in self.pointer }
            window.contentView?.addSubview(label)
        }
        var on: NSPoint { label.convert(NSPoint(x: label.bounds.midX, y: label.bounds.midY), to: nil) }
        func look(_ p: NSPoint?) -> Bool { pointer = p; label.tick(); return label.sharp }
    }

    @Test func aLabelShownByThePointer() {
        let b = Bench(.hover), off = NSPoint(x: 399, y: 99)
        #expect(!b.look(b.on), "one that appears under a resting pointer shows nothing")
        #expect(!b.look(off) && b.look(b.on) && b.label.drawnText == Self.address && !b.look(off) && b.label.drawnText == AddressText.standIn)
        b.label.click(); #expect(!b.label.sharp, "a click is not its trigger")
        // cut off under the pointer: hidden, and it stays so until the pointer comes anew
        #expect(b.look(b.on))
        b.there = false; #expect(!b.look(b.on))
        b.there = true; #expect(!b.look(b.on) && !b.look(off) && b.look(b.on))
        b.label.cutOff(); #expect(!b.label.sharp && !b.look(b.on))
        #expect(b.label.accessibilityLabel() == "hidden address")
    }

    @Test func aLabelShownByAClick() {
        let b = Bench(.click), off = NSPoint(x: 399, y: 99)
        #expect(!b.look(off) && !b.look(b.on), "the pointer shows nothing")
        b.label.click(); #expect(b.look(b.on) && !b.look(off) && !b.look(b.on))
    }

    /// Two settings of one process don't meet: each view goes by the one it was given.
    @Test func eachViewFollowsItsOwnSetting() {
        let mine = AddressPrivacy(blur: false), other = AddressPrivacy(blur: true)
        #expect(!AddressLabel(address: Self.address, privacy: mine).blurred && AddressLabel(address: Self.address, privacy: other).blurred)
        let v = BlurredAddress(address: Self.address, revealTrigger: .hover, privacy: mine), w = BlurredAddress(address: Self.address, privacy: other)
        #expect(!v.blurred && w.blurred)
        other.apply(blur: false)
        #expect(!w.blurred && AddressPrivacy.shared.blur)
    }
}
