// The SwiftUI layer of AddressPrivacy, on top of AddressText and AddressPrivacy: the views that draw an address blurred
// until it is revealed.

import SwiftUI
import AppKit

/// An address that is hidden at rest and readable after a CLICK on it (or while `revealed`, when the app's own reveal is on,
/// a key around it, say, or a peek). The pointer being on it shows nothing: it only changes the cursor to a pointing hand,
/// the one hint that the address can be clicked. What is blurred is the stand-in (AddressText.standIn), never the address;
/// the address is drawn only while it is revealed, and there is no cross-fade between the two (an instant swap: a recording
/// must never catch a half-blurred frame).
///
/// A shown address is hidden again by a second click, when the pointer leaves it, when the pointer is cut off with no exit
/// (the window or the app loses focus, a menu starts tracking, the window is ordered out, covered or closes:
/// `AddressPrivacy.hoverEnded`), when the view goes away, when its address changes and when `clickable` or the blur turns
/// off: nothing stays readable once the user looks away.
///
/// The click belongs to the address: it is not passed on to a Button or an `onTapGesture` row the address sits in (a
/// SwiftUI tap on a child wins over its parent's; Checks/addressprivacy proves it). The exception is a pop-up `Menu`: its
/// label can't be kept from opening it, so an address in a Menu's label is shown AND the menu opens, and the menu's tracking
/// ends the reveal at once: there pass `clickable: false` (no click handling, no cursor, the click reaches the parent; the
/// address stays blurred unless `revealed`). With the blur off the view is plain text with no click handling and no cursor.
///
/// `revealTrigger: .hover` is the other rule, for an app that shows an address as the pointer comes onto it: then the pointer
/// shows it and its leaving hides it; there is no click handling and no hand (every click is the parent's), and a pointer cut
/// off with no exit has to come onto it again.
///
/// Layout: the view is as wide as the STAND-IN, whatever the address (`reserve`; false where the text flows, in a sentence,
/// where it is as wide as what it draws). A revealed address longer than that is truncated, a shorter one leaves room: its
/// length is never in a neighbour's position.
///
/// Accessibility: the view is an element of its own, labelled "hidden address" (the address itself while the blur is off);
/// what is around it stays readable. A reveal never changes the label.
///
/// `blur`: a test override of the setting (nil: `privacy`'s, AddressPrivacy.shared unless the app passes its own); it reaches
/// what is drawn and what is spoken. The font, weight and colour are the caller's.
public struct BlurredAddress: View {
    public let address: String
    public var size: CGFloat
    public var revealed: Bool
    public var reserve: Bool
    /// false: no click handling and no pointing hand, so a click reaches the parent (the label of a pop-up `Menu`, where the
    /// click opens the menu and the menu's tracking would end a reveal at once). The address then stays blurred unless
    /// `revealed`; the caller decides. Default true.
    public var clickable: Bool
    public var blur: Bool?
    public var revealTrigger: RevealTrigger
    @State private var gate = AddressRevealGate(seen: 0)
    @State private var handShown = false
    @State private var pointerInside = false
    @ObservedObject private var privacy: AddressPrivacy

    public init(address: String, size: CGFloat = 12.5, revealed: Bool = false, reserve: Bool = true, clickable: Bool = true,
                blur: Bool? = nil, revealTrigger: RevealTrigger = .click, privacy: AddressPrivacy = .shared) {
        self.address = address; self.size = size; self.revealed = revealed; self.reserve = reserve; self.clickable = clickable; self.blur = blur
        self.revealTrigger = revealTrigger; self.privacy = privacy
    }

    /// A click on it now shows or hides it.
    private var takesClicks: Bool { blurred && clickable && revealTrigger == .click }

    /// Whether the address is blurred now: the override, or the app's setting.
    public var blurred: Bool { blur ?? privacy.blur }
    /// Whether the address is drawn readable now.
    public var readable: Bool { gate.isOn(at: privacy.hoverEnded) || revealed || !blurred }

    /// The text the view draws: the address while readable, else the stand-in (the body draws exactly this).
    public static func drawn(address: String, readable: Bool, blur: Bool) -> String {
        AddressText.drawn(address: address, revealed: readable, blur: blur)
    }
    /// What the view says to accessibility: "hidden address" while blurred, the address when the blur is off. (Never the
    /// address because of a click: VoiceOver gets the words for the setting, not for what is on screen.)
    public static func spoken(address: String, blur: Bool) -> String { AddressText.sentence(address: address, blur: blur) }

    /// The blur radius for a text size: none while the address is meant to be read (or the blur is turned off).
    public static func blurRadius(size: CGFloat, revealed: Bool, blur: Bool = true) -> CGFloat {
        revealed || !blur ? 0 : (size * 0.21 * 100).rounded() / 100
    }

    // The pointing hand: the one hint of the click. It is worked out from where the pointer is (`pointerInside`, kept from the
    // enter and exit onHover reports) and whether the address is blurred and clickable: pushed when all three hold, popped
    // when one stops (the pointer leaving or cut off, the blur going off, `clickable` turning false, the view going away). A
    // change of setting under a resting pointer brings it. A cut-off pointer may never report an exit (its window ordered
    // out), and a hand left pushed would stay over the whole app: it counts as gone until it comes back in. Every push is
    // matched by one pop through `handShown`, whichever path ends it.
    private func hand(_ on: Bool) {
        if on, !handShown { NSCursor.pointingHand.push(); handShown = true }
        if !on, handShown { NSCursor.pop(); handShown = false }
    }
    private func syncHand(inside: Bool? = nil) { hand((inside ?? pointerInside) && takesClicks) }

    public var body: some View {
        let text = Text(Self.drawn(address: address, readable: readable, blur: blurred)).lineLimit(1).truncationMode(.tail)
            .blur(radius: Self.blurRadius(size: size, revealed: readable, blur: blurred))
        Group {
            if reserve && blurred {
                // the room is the stand-in's alone (nothing drawn there); the text is laid over it and truncated to it
                // (with the blur off there is nothing to hide: the address takes the room it needs)
                Text(AddressText.standIn).lineLimit(1).hidden()
                    .overlay(alignment: .leading) { text }
            } else {
                text
            }
        }
        .contentShape(Rectangle())
        // a click shows (or hides) it, and goes no further; blur off: no click handling at all
        .gesture(TapGesture().onEnded { gate.click(counter: privacy.hoverEnded) }, including: takesClicks ? .all : .none)
        .onHover { inside in
            pointerInside = inside
            if !inside { gate.pointerLeft() } else if revealTrigger == .hover, blurred { gate.pointerCame(counter: privacy.hoverEnded) }
            syncHand(inside: inside)
        }
        .onChange(of: privacy.hoverEnded) { gate.sync($0); pointerInside = false; syncHand(inside: false) }
        // (the new value is the one handed in: the closure's own `blurred` and `clickable` may still be the old body's)
        .onChange(of: blurred) { on in if !on { gate.reset() }; hand(pointerInside && on && clickable && revealTrigger == .click) }
        .onChange(of: clickable) { on in if !on { gate.reset() }; hand(pointerInside && blurred && on && revealTrigger == .click) }
        .onChange(of: revealTrigger) { new in gate.reset(); hand(pointerInside && blurred && clickable && new == .click) }
        .onChange(of: address) { _ in gate.reset() }
        .onDisappear { pointerInside = false; syncHand(inside: false); gate.reset() }
        .transaction { $0.animation = nil }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Self.spoken(address: address, blur: blurred))
    }
}
