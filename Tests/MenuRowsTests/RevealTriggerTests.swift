import AddressPrivacy
import AppKit
import Testing
@testable import MenuRows

@MainActor @Suite struct RevealTriggerTests {
    static let address = "zed.sample@example.com"
    let privacy = AddressPrivacy(blur: true)

    func row(_ trigger: RevealTrigger, enabled: Bool = true, picked: @escaping () -> Void = {}) -> MenuAccountRowView {
        let v = MenuAccountRowView(row: MenuAccountRow(prefix: "Switch to ", address: Self.address, inUse: false, note: "Last used yesterday", enabled: enabled),
                                   revealTrigger: trigger, privacy: privacy, pick: picked)
        v.standInMenuLit(true); v.pointer(true)
        return v
    }
    func onAddress(_ v: MenuAccountRowView) -> NSPoint { NSPoint(x: v.addressRect.midX, y: v.addressRect.midY) }
    func beside(_ v: MenuAccountRowView) -> NSPoint { NSPoint(x: 20, y: v.addressRect.midY) }
    /// The row's action runs in the run loop's next turn.
    func turn() { RunLoop.main.run(until: Date().addingTimeInterval(0.02)) }

    @Test func thePointerShowsItByDefault() {
        let v = row(.hover)
        #expect(v.sharp && v.drawnAddress == Self.address)
        v.pointer(false); #expect(!v.sharp && v.drawnAddress == AddressText.standIn)
        let plain = MenuAccountRowView(row: MenuAccountRow(address: Self.address, inUse: false)) {}
        #expect(plain.revealTrigger == .hover)
    }

    @Test func aClickShowsItAndKeepsTheMenuOpen() {
        var picked = 0
        let v = row(.click) { picked += 1 }
        #expect(!v.sharp, "the pointer on the row shows nothing")
        v.highlighted = true; #expect(!v.sharp, "nor does a picture of it lit"); v.highlighted = false
        v.hover(at: onAddress(v)); #expect(v.handShown && !v.sharp)
        v.click(at: onAddress(v)); turn()
        #expect(v.sharp && v.drawnAddress == Self.address && picked == 0 && !v.handShown)
        v.hover(at: onAddress(v)); #expect(v.sharp)
        v.click(at: onAddress(v)); turn()
        #expect(picked == 1, "a click on an address that reads is the row's")
    }

    @Test func everythingThatEndsAClicksReveal() {
        func shown() -> MenuAccountRowView { let v = row(.click); v.click(at: onAddress(v)); #expect(v.sharp); return v }
        var v = shown(); v.hover(at: beside(v)); #expect(!v.sharp, "the pointer left the address")
        v = shown(); v.hover(at: nil); #expect(!v.sharp)
        v = shown(); privacy.endHover(); #expect(!v.sharp, "cut off")
        v = shown(); v.forgetPointer(); v.standInMenuLit(true); #expect(!v.sharp, "the menu closed")
        v = shown(); v.standInMenuLit(false); v.standInMenuLit(true); #expect(!v.sharp, "the light went and came back")
        // what is spoken and typed never changes
        #expect(v.title == "Switch to hidden address" && v.accessibilityLabel()?.contains("sample") == false)
    }

    @Test func aClickElsewhereIsTheRows() {
        var picked = 0
        let v = row(.click) { picked += 1 }
        v.click(at: beside(v)); turn()
        #expect(picked == 1 && !v.sharp)
        // with nothing hidden, on the address too
        privacy.apply(blur: false)
        let open = row(.click) { picked += 1 }
        open.hover(at: onAddress(open)); open.click(at: onAddress(open)); turn()
        #expect(picked == 2 && open.sharp && !open.handShown)
        privacy.apply(blur: true)
        let off = row(.click, enabled: false) { picked += 1 }
        off.hover(at: onAddress(off)); off.click(at: onAddress(off)); turn()
        #expect(picked == 2 && !off.sharp && !off.handShown, "a disabled row does nothing")
    }

    /// A row drawn hidden is the same picture for any address, by either trigger.
    @Test func hiddenRowsLookTheSame() throws {
        func picture(_ address: String, _ trigger: RevealTrigger) throws -> Data {
            let v = MenuAccountRowView(row: MenuAccountRow(address: address, inUse: false), revealTrigger: trigger, privacy: privacy) {}
            v.standInMenuLit(true); v.pointer(false)
            let rep = try #require(v.bitmapImageRepForCachingDisplay(in: v.bounds))
            v.cacheDisplay(in: v.bounds, to: rep)
            return try #require(rep.tiffRepresentation)
        }
        #expect(try picture(Self.address, .click) == picture("q@e.test", .click))
        #expect(try picture(Self.address, .click) == picture("alexandra.long.name@sample-domain.example.net", .hover))
    }
}
