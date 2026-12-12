// The AddressPrivacy module's own checks (Checks/run.sh addressprivacy): only the module (Privacy/), no app code, no window
// on screen (the click checks use an invisible borderless window far off screen), no real mouse (synthetic events only), no
// Keychain, nothing written outside Checks/.work. Sample addresses only (example.com and the like,
// reserved names).
//
// What they prove, for every way an app can show an address: with the blur on, what is drawn, put in a sentence or spoken
// is the fixed stand-in or "hidden address" and never any part of the real address (asserted on the string each piece
// draws, and, for the views, on the pixels too: they draw the same for two addresses and are not blank); with the blur off,
// or on an explicit reveal (a click on it, a peek), it is the real address; the room is the stand-in's alone, so the address's
// length is never in a neighbour's position; a reveal ends reliably; and the setting is a value the app passes in. The click
// checks send real mouse events to a hosting view in an invisible borderless window far off screen.

import AddressPrivacy
import AppKit
import SwiftUI

var failed = 0, passed = 0
func check(_ name: String, _ ok: Bool, _ detail: @autoclosure () -> String = "") {
    if ok { passed += 1 } else { failed += 1; print("FAIL \(name) \(detail())") }
}
func spin(_ s: TimeInterval = 0.2) { RunLoop.current.run(until: Date().addingTimeInterval(s)) }

let samples = ["zed.sample@example.com", "kim@example.org", "q@e.test", "alexandra.long.name@sample-domain.example.net", "ultra-1@example.com"]
let one = samples[0], two = samples[1], long = samples[3]
let uuid = "1A2B3C4D-5E6F-4A8B-9C0D-1E2F3A4B5C6D"

/// The pieces of an address a candidate match could use: the local part, the domain, each word of three letters or more
/// (".com" is the stand-in's own ending, so "com" is no piece), and its first letter before the @.
func parts(_ a: String) -> [String] {
    let at = a.firstIndex(of: "@")!
    var out = [String(a[..<at]), String(a[a.index(after: at)...])]
    out += a.split(whereSeparator: { !$0.isLetter && !$0.isNumber }).map(String.init)
    return out.filter { $0.count >= 3 && $0 != "com" }          // (one or two letters are in any text)
}
/// Whether a string holds any part of the address: a piece, its first letter next to an @ or a dot, a bullet mask.
func leaks(_ s: String, of a: String) -> Bool {
    parts(a).contains { s.contains($0) } || s.contains(String(a.prefix(1)) + "@") || s.contains("•")
}

// ── the plain forms (Foundation only): drawn, sentence, short ───────────────────────────────────────────────
check("stand-in: one fixed string, address-shaped (letters, an @, .com)", AddressText.standIn == "abcdefghijkl@mnopqrst.com"
      && AddressText.standIn.contains("@") && AddressText.standIn.hasSuffix(".com"))
check("drawn: the stand-in for every address with the blur on, nothing revealed",
      Set(samples.map { AddressText.drawn(address: $0, revealed: false, blur: true) }) == [AddressText.standIn])
check("drawn: never any part of any sample address", samples.allSatisfy { !leaks(AddressText.drawn(address: $0, blur: true), of: $0) })
check("drawn: the same length for an 8- and a 45-letter address (no length in it)",
      AddressText.drawn(address: "q@e.test", blur: true).count == AddressText.drawn(address: long, blur: true).count)
check("drawn: revealed it is the address; with the blur off too", samples.allSatisfy {
    AddressText.drawn(address: $0, revealed: true, blur: true) == $0 && AddressText.drawn(address: $0, blur: false) == $0 })
check("drawn: the default is no reveal", AddressText.drawn(address: one, blur: true) == AddressText.standIn)
let attrs: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: 12)]
let attributed = AddressText.attributed(address: one, blur: true, attributes: attrs)
check("attributed: the stand-in with the caller's attributes, never the address",
      attributed.string == AddressText.standIn && !leaks(attributed.string, of: one) && (attributed.attribute(.font, at: 0, effectiveRange: nil) as? NSFont) == (attrs[.font] as? NSFont))
check("attributed: revealed or blur off, the address",
      AddressText.attributed(address: one, revealed: true, blur: true).string == one && AddressText.attributed(address: one, blur: false).string == one)

check("sentence: 'hidden address' for every address while the blur is on, holding nothing of it (no first letter, no length, no domain, no dots)",
      samples.allSatisfy { AddressText.sentence(address: $0, blur: true) == "hidden address" && !leaks(AddressText.sentence(address: $0, blur: true), of: $0) }
      && AddressText.hidden == "hidden address")
check("sentence: the address itself with the blur off, or on an explicit reveal",
      samples.allSatisfy { AddressText.sentence(address: $0, blur: false) == $0 && AddressText.sentence(address: $0, revealed: true, blur: true) == $0 })
check("sentence: words(_:blur:) and the old maskEmail say the same, the same for every address",
      samples.allSatisfy { AddressText.words($0, blur: true) == "hidden address" && AddressText.mask($0) == "hidden address" })
check("sentence: a template's {} places are filled in order, hidden, never with the address",
      AddressText.sentence("Signed in as {}, not {}.", addresses: [one, two], blur: true) == "Signed in as hidden address, not hidden address."
      && AddressText.sentence("Signed in as {}, not {}.", addresses: [one, two], blur: false) == "Signed in as \(one), not \(two)."
      && AddressText.sentence("Forget {}?", addresses: [one], blur: true) == "Forget hidden address?"
      && AddressText.sentence("no pieces", addresses: [one], blur: true) == "no pieces")
check("short: 'hidden address' while hidden (no first letter or dots), the part before the @ when shown",
      samples.allSatisfy { AddressText.short(address: $0, blur: true) == "hidden address" && !leaks(AddressText.short(address: $0, blur: true), of: $0) }
      && AddressText.short(address: one, blur: false) == "zed.sample" && AddressText.short(address: one, revealed: true, blur: true) == "zed.sample"
      && AddressText.short(address: "not an address", blur: false) == "not an address")
check("short: a row built from it holds nothing of the address ('Switch to hidden address')",
      !leaks("Switch to " + AddressText.short(address: one, blur: true), of: one) && "Switch to \(AddressText.short(address: two, blur: true))" == "Switch to hidden address")

// account ids count as hidden
check("ids: a UUID or its first characters are something to hide, like an address; ordinary words are not",
      AddressText.needsHiding(uuid) && AddressText.needsHiding("1a2b3c4d") && AddressText.needsHiding("1a2b3c4d-5e6f") && AddressText.needsHiding(one)
      && !AddressText.needsHiding("Main") && !AddressText.needsHiding("account") && !AddressText.needsHiding("12345"))
check("ids: an id of letters a-f only is hidden too (hiding only those with a digit would give the others away)",
      AddressText.needsHiding("deadbeef") && AddressText.needsHiding("feedface-cafe") && !AddressText.needsHiding("deadbee") && !AddressText.needsHiding("deadbeeg"))
check("ids: through the forms an id is the stand-in / 'hidden address', never itself, unless revealed",
      AddressText.sentence(id: uuid, blur: true) == "hidden address" && !AddressText.sentence(id: uuid, blur: true).contains("1A2B")
      && AddressText.drawn(address: uuid, blur: true) == AddressText.standIn && AddressText.sentence(id: uuid, revealed: true, blur: true) == uuid)

// ── the setting is a value the app passes in; the module reads no key of its own ──────────────────────────────
do {
    let s = AddressPrivacy(blur: true)
    check("setting: an instance takes the value given, and the shared one is untouched by it", s.blur && AddressPrivacy.shared.blur)
    s.apply(blur: false)
    check("setting: apply(blur:) takes it", !s.blur && AddressPrivacy.shared.blur)
    final class Store: AddressBlurStore { var blurAddresses = false }
    let st = Store()
    s.apply(blur: true)
    s.store = st
    check("setting: a store (optional) is read when it is set", !s.blur)
    st.blurAddresses = true
    s.setBlur(false)
    check("setting: setBlur takes it and writes it back to the store", !s.blur && !st.blurAddresses)
    s.apply(blur: true)
    check("setting: apply(blur:) alone writes nothing (the app keeps its own storage)", s.blur && !st.blurAddresses)
    let shared = AddressPrivacy.shared
    shared.apply(blur: true)
    check("setting: the static conveniences read the shared setting",
          AddressPrivacy.words(one) == "hidden address" && AddressPrivacy.drawn(address: one) == AddressText.standIn
          && AddressPrivacy.drawn(address: one, revealed: true) == one && AddressPrivacy.short(address: one) == "hidden address" && AddressPrivacy.standIn == AddressText.standIn)
    shared.apply(blur: false)
    check("setting: …and follow it", AddressPrivacy.words(one) == one && AddressPrivacy.drawn(address: one) == one && AddressPrivacy.short(address: one) == "zed.sample")
    shared.apply(blur: true)
}
check("setting: the module reads no key of its own: on until an app says otherwise", AddressPrivacy().blur)

// ── the reveal gate: a click, the pointer leaving, a pointer cut off, an outside reveal (a peek) ───────────
do {
    var g = AddressRevealGate()
    check("gate: at rest nothing is revealed", !g.on)
    // (the pointer coming has no call at all: hovering never shows an address; the other calls only ever hide)
    g.pointerLeft(); g.sync(AddressPrivacy.shared.hoverEnded + 1); g.reset()
    check("gate: nothing but a click or a peek turns it on (the pointer leaving, a sync, a reset never do)", !g.on && !g.isOn(at: AddressPrivacy.shared.hoverEnded))
    g.sync(AddressPrivacy.shared.hoverEnded)
    g.click()
    check("gate: a click on it reveals", g.on)
    g.click()
    check("gate: a second click blurs it again", !g.on)
    g.click()
    g.pointerLeft()
    check("gate: the pointer leaving blurs it again", !g.on)
    g.pointerLeft()
    check("gate: …the pointer leaving a blurred address changes nothing", !g.on)
    g.click()
    g.sync(AddressPrivacy.shared.hoverEnded)
    check("gate: with no cut-off pointer in between, the sync changes nothing", g.on)
    AddressPrivacy.shared.endHover()
    g.sync(AddressPrivacy.shared.hoverEnded)
    check("gate: a pointer cut off (no exit comes) ends it", !g.on)
    g.sync(AddressPrivacy.shared.hoverEnded)
    check("gate: …and it stays ended until the address is clicked again", !g.on)
    g.click()
    check("gate: …when it is, it reveals again", g.on)
    g.reset()
    check("gate: a view that went away or whose text changed ends it there and then", !g.on)
    var p = AddressRevealGate()
    p.peek = true
    check("gate: an outside reveal (a peek) reveals with no click", p.on)
    p.pointerLeft()
    check("gate: …the pointer leaving doesn't end it", p.on)
    AddressPrivacy.shared.endHover()
    p.sync(AddressPrivacy.shared.hoverEnded)
    check("gate: …nor does a pointer cut off (a peek is the app's own)", p.on)
    p.peek = false
    check("gate: …and the app turning it off blurs it", !p.on)

    // a view that computes the reveal in its body from the counter is never one update late
    var q = AddressRevealGate()
    q.click()
    let now = AddressPrivacy.shared.hoverEnded
    check("gate: isOn(at:) with the counter as the gate last saw it: revealed", q.isOn(at: now))
    check("gate: …at once false when the counter has moved on (the pointer was cut off), before any sync", !q.isOn(at: now + 1) && q.on)
    q.click(counter: now + 1)
    check("gate: …a click then reveals again (the cut-off reveal was over: it is not a second click that hides)", q.isOn(at: now + 1))
    q.sync(now + 1)
    check("gate: …and a sync to the counter it has now changes nothing", q.on && q.isOn(at: now + 1))
    q.sync(now + 2)
    check("gate: …a sync to a newer one ends it", !q.on && !q.isOn(at: now + 2))
    var pk = AddressRevealGate(); pk.peek = true
    check("gate: a peek is revealed whatever the counter", pk.isOn(at: now + 5))

    // a reveal ends by itself when the app loses focus, a window loses focus or closes, a menu starts tracking
    let before = AddressPrivacy.shared.hoverEnded
    NotificationCenter.default.post(name: NSApplication.didResignActiveNotification, object: nil)
    spin(0.05)
    check("ends: the app losing focus (the user switches to another app) counts as a hover cut short", AddressPrivacy.shared.hoverEnded > before)
    let b2 = AddressPrivacy.shared.hoverEnded
    NotificationCenter.default.post(name: NSMenu.didBeginTrackingNotification, object: nil)
    spin(0.05)
    check("ends: a menu starting to track (no exit comes while it does) counts too", AddressPrivacy.shared.hoverEnded > b2)
    let b3 = AddressPrivacy.shared.hoverEnded
    let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 100, height: 100), styleMask: [.borderless], backing: .buffered, defer: true)
    NotificationCenter.default.post(name: NSWindow.didResignKeyNotification, object: w)
    spin(0.05)
    let b4 = AddressPrivacy.shared.hoverEnded
    NotificationCenter.default.post(name: NSWindow.willCloseNotification, object: w)
    spin(0.05)
    check("ends: a window losing focus, and a window closing, count too", b4 > b3 && AddressPrivacy.shared.hoverEnded > b4)
}

// ── the views ──────────────────────────────────────────────────────────────────────────────────────────
check("view: BlurredAddress draws the stand-in at rest, never any part of the address",
      samples.allSatisfy { let d = BlurredAddress.drawn(address: $0, readable: false, blur: true); return d == AddressText.standIn && !leaks(d, of: $0) })
check("view: …the address when readable (a click, a peek or `revealed`), and when the blur is off",
      BlurredAddress.drawn(address: one, readable: true, blur: true) == one && BlurredAddress.drawn(address: one, readable: false, blur: false) == one)
check("view: it says 'hidden address' to accessibility, whether or not it was clicked; the address only with the blur off",
      samples.allSatisfy { BlurredAddress.spoken(address: $0, blur: true) == "hidden address" } && BlurredAddress.spoken(address: one, blur: false) == one)
check("view: the blur radius is a fifth of the text size at rest, none when revealed or off",
      abs(BlurredAddress.blurRadius(size: 12.5, revealed: false) - 2.625) < 0.01 && BlurredAddress.blurRadius(size: 12.5, revealed: true) == 0
      && BlurredAddress.blurRadius(size: 12.5, revealed: false, blur: false) == 0)
check("view: a test override of the setting reaches the view (blur: true hides whatever the app's setting is)",
      BlurredAddress(address: one, blur: true).blurred && !BlurredAddress(address: one, blur: false).blurred)

/// A view's picture (pixels, as tiff data) and how many of its pixels are lit (not the black background).
@MainActor func rendered<V: View>(_ v: V) -> NSImage? {
    let r = ImageRenderer(content: v.environment(\.colorScheme, .dark).background(Color.black))
    r.scale = 2
    return r.nsImage
}
func lit(_ image: NSImage?) -> Int {
    guard let tiff = image?.tiffRepresentation, let rep = NSBitmapImageRep(data: tiff) else { return -1 }
    var n = 0
    for y in 0..<rep.pixelsHigh { for x in 0..<rep.pixelsWide {
        if let c = rep.colorAt(x: x, y: y)?.usingColorSpace(.genericGray), c.whiteComponent > 0.08 { n += 1 }
    } }
    return n
}
if #available(macOS 14, *) {
    MainActor.assumeIsolated {
        let a = rendered(BlurredAddress(address: one, blur: true)), b = rendered(BlurredAddress(address: two, blur: true))
        check("view pixels: hidden, two different addresses look exactly alike (the stand-in blurred), so nothing of either is in the picture",
              a?.tiffRepresentation != nil && a?.tiffRepresentation == b?.tiffRepresentation)
        check("view pixels: …and the hidden picture is not blank (the stand-in really draws)", lit(a) > 200, "\(lit(a)) lit pixels")
        let sharpA = rendered(BlurredAddress(address: one, revealed: true, blur: true))
        check("view pixels: revealed it is the address (a different picture, and two addresses differ)",
              sharpA?.tiffRepresentation != a?.tiffRepresentation && sharpA?.tiffRepresentation != rendered(BlurredAddress(address: two, revealed: true, blur: true))?.tiffRepresentation && lit(sharpA) > 200)
        check("view pixels: with the blur off (the override) it draws the address at rest, whole (the room is its own, nothing to hide)",
              rendered(BlurredAddress(address: one, blur: false))?.tiffRepresentation == rendered(BlurredAddress(address: one, revealed: true, blur: false))?.tiffRepresentation
              && rendered(BlurredAddress(address: one, blur: false))?.tiffRepresentation != a?.tiffRepresentation)
        check("view pixels: the same short and very long address look alike hidden",
              rendered(BlurredAddress(address: "q@e.test", blur: true))?.tiffRepresentation == rendered(BlurredAddress(address: long, blur: true))?.tiffRepresentation)

        // layout: an address longer than the stand-in, in a real container, leaves a neighbour where a short one does
        func width<V: View>(_ v: V) -> CGFloat {
            let h = NSHostingView(rootView: v)
            return h.fittingSize.width
        }
        func row(_ address: String, revealed: Bool, reserve: Bool = true) -> some View {
            HStack(spacing: 0) {
                Text("Account ")
                BlurredAddress(address: address, revealed: revealed, reserve: reserve, blur: true)
                Image(systemName: "chevron.down")
            }
        }
        let shortHidden = width(row("q@e.test", revealed: false)), longHidden = width(row(long, revealed: false)), usualHidden = width(row(one, revealed: false))
        check("layout: hidden, a short, a usual and a very long address leave the neighbour (the chevron) at the same place: the room is the stand-in's alone",
              shortHidden == longHidden && longHidden == usualHidden && shortHidden > 0, "\(shortHidden) \(usualHidden) \(longHidden)")
        check("layout: …revealed too: the long address is truncated to the room, the short one leaves room; nothing moves",
              width(row(long, revealed: true)) == longHidden && width(row("q@e.test", revealed: true)) == shortHidden && width(row(one, revealed: true)) == usualHidden)
        let flowing = width(row(long, revealed: false, reserve: false))
        check("layout: inline in flowing text (no reserve) the hidden address is the stand-in's width too", flowing == width(row(one, revealed: false, reserve: false)) && flowing > 0)
        let two1 = NSHostingView(rootView: row(long, revealed: false).frame(width: 600, alignment: .leading))
        let heightHidden = two1.fittingSize.height
        let two2 = NSHostingView(rootView: row(long, revealed: true).frame(width: 600, alignment: .leading))
        check("layout: no jump in height on a reveal (one line, whatever the address)", heightHidden == two2.fittingSize.height && heightHidden > 0)
    }

    // ── the click: real mouse events into a real hosting view (an invisible borderless window far off screen, never on screen)
    // A hidden address is shown by a click on it and not by the pointer being on it; a second click, the pointer leaving, a
    // pointer cut off, the view going away and a change of address hide it; the blur off is plain text with no click handling;
    // and the click is the address's: it never reaches the Button or the tap row it sits in.
    MainActor.assumeIsolated {
        var log: [String] = []
        func stage<V: View>(_ v: V) -> (NSWindow, NSHostingView<AnyView>) {
            let host = NSHostingView(rootView: AnyView(v.padding(10).environment(\.colorScheme, .dark)))
            let w = NSWindow(contentRect: NSRect(origin: NSPoint(x: -4000, y: -4000), size: host.fittingSize), styleMask: [.borderless], backing: .buffered, defer: false)
            w.contentView = host; w.alphaValue = 0.01; w.orderFrontRegardless()
            spin(0.3)
            return (w, host)
        }
        func mouse(_ w: NSWindow, _ type: NSEvent.EventType, _ p: NSPoint) -> NSEvent {
            NSEvent.mouseEvent(with: type, location: p, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: w.windowNumber,
                               context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!
        }
        func click(_ w: NSWindow, _ p: NSPoint) { w.sendEvent(mouse(w, .leftMouseDown, p)); spin(0.05); w.sendEvent(mouse(w, .leftMouseUp, p)); spin(0.2) }
        func picture(_ h: NSView) -> Data? {
            guard let rep = h.bitmapImageRepForCachingDisplay(in: h.bounds) else { return nil }
            h.cacheDisplay(in: h.bounds, to: rep)
            return rep.tiffRepresentation
        }
        func line(_ a: String = one, revealed: Bool = false, blur: Bool = true) -> some View {
            HStack(spacing: 0) { Text("Account "); BlurredAddress(address: a, revealed: revealed, blur: blur); Text(" end") }
        }
        AddressPrivacy.shared.apply(blur: true)

        let (w, h) = stage(line())
        let mid = NSPoint(x: h.bounds.midX, y: h.bounds.midY)
        let rest = picture(h)
        let (rw, rh) = stage(line(revealed: true))
        let shown = picture(rh)
        rw.orderOut(nil)
        check("click: the staged hidden and shown pictures differ (the harness sees a reveal)", rest != nil && shown != nil && rest != shown)

        // (The pointer's coming and going can't be driven here: SwiftUI's onHover takes its enters and exits from the window
        // server's tracking, which a synthetic event can't forge. What it does is in the gate's checks above: `pointerLeft`
        // hides, and nothing but a click or a peek turns the gate on. The cursor is for a hand check in an app.)
        click(w, mid)
        check("click: a click on it shows the address (the same picture as a revealed one)", picture(h) == shown)
        click(w, mid)
        check("click: a second click hides it again", picture(h) == rest)
        click(w, mid)
        AddressPrivacy.shared.endHover()
        spin(0.2)
        check("click: a pointer cut off with no exit (a menu tracking, the window hidden, focus lost: hoverEnded) hides it", picture(h) == rest)
        click(w, mid)
        check("click: …one click shows it again (the cut-off reveal was over: that click is not a second one)", picture(h) == shown)
        h.rootView = AnyView(line(two).padding(10).environment(\.colorScheme, .dark)); spin(0.2)
        check("click: a change of address hides it", picture(h) == rest)
        click(w, mid)
        h.rootView = AnyView(EmptyView()); spin(0.2)
        h.rootView = AnyView(line().padding(10).environment(\.colorScheme, .dark)); spin(0.2)
        // (SwiftUI's @State dies with the view, so this only shows that a view taken out and put back starts hidden; what
        // onDisappear adds, for a view kept alive, is the same `reset()` the gate's own check holds)
        check("click: a view taken out of the tree and put back starts hidden", picture(h) == rest)
        // a window that goes away with no event we watch (not key, ordered out, covered): its occlusion state ends the reveal
        click(w, mid)
        check("click: (staged again) a click shows the address", picture(h) == shown)
        NotificationCenter.default.post(name: NSWindow.didChangeOcclusionStateNotification, object: w)      // w is not visible (offscreen)
        spin(0.2)
        check("click: a window whose occlusion state no longer holds visible ends the reveal (it is hidden when the window returns)",
              !w.occlusionState.contains(.visible) && picture(h) == rest)
        click(w, mid)
        let tip = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 50, height: 20), styleMask: [.borderless], backing: .buffered, defer: true)
        tip.ignoresMouseEvents = true                                      // a tooltip's kind: it can hold no clicked address
        NotificationCenter.default.post(name: NSWindow.didChangeOcclusionStateNotification, object: tip)
        spin(0.2)
        check("click: …a window that ignores the mouse (a tooltip) changing its occlusion ends nothing", picture(h) == shown)
        click(w, mid)
        check("click: …a click hides it again", picture(h) == rest)

        // a clickable that turns false while the address is shown hides it
        final class Flag: ObservableObject { @Published var clickable = true }
        struct Switchable: View {
            @ObservedObject var flag: Flag
            var body: some View { HStack(spacing: 0) { Text("Account "); BlurredAddress(address: one, clickable: flag.clickable, blur: true); Text(" end") } }
        }
        let flag = Flag()
        let (fw, fh) = stage(Switchable(flag: flag))
        let fmid = NSPoint(x: fh.bounds.midX, y: fh.bounds.midY), frest = picture(fh)
        click(fw, fmid)
        check("clickable: a click shows it while clickable", picture(fh) == shown)
        flag.clickable = false; spin(0.3)
        check("clickable: …turning it false while shown hides it", picture(fh) == frest)
        flag.clickable = true; spin(0.3)
        check("clickable: …and turning it true again doesn't bring it back", picture(fh) == frest)
        fw.orderOut(nil)

        // the shared setting going off and on while a BlurredAddress (blur: nil, the app's setting) is shown: it is hidden after.
        // A never-clicked control goes through the same switches (a never-clicked address also looks different after off/on,
        // so a picture from before is no reference)
        func throughSwitches(clicked: Bool) -> (Data?, Data?) {
            AddressPrivacy.shared.apply(blur: true)
            let (sw, sh) = stage(HStack(spacing: 0) { Text("Account "); BlurredAddress(address: one); Text(" end") })
            let smid = NSPoint(x: sh.bounds.midX, y: sh.bounds.midY)
            let before = picture(sh)
            if clicked { click(sw, smid) }
            AddressPrivacy.shared.apply(blur: false); spin(0.2)
            AddressPrivacy.shared.apply(blur: true); spin(0.3)
            let after = picture(sh)
            sw.orderOut(nil)
            return (before, after)
        }
        let control = throughSwitches(clicked: false), clickedOne = throughSwitches(clicked: true)
        check("setting: a shown address is hidden once the shared setting has gone off and on (same picture as a never-clicked control through the same switches)",
              control.1 != nil && clickedOne.1 == control.1 && clickedOne.0 == control.0)
        w.orderOut(nil)

        // the blur off: plain text, no click handling, no hand. The click is not kept for later either: with the setting off a
        // click, then the setting on, leaves it hidden (a picture of a plain address at rest can't tell)
        AddressPrivacy.shared.apply(blur: true)
        let (pw, ph) = stage(line(blur: false))
        let plain = picture(ph), pmid = NSPoint(x: ph.bounds.midX, y: ph.bounds.midY)
        click(pw, pmid)
        check("click: with the blur off a click changes nothing (the address is plain, whole, at rest)", picture(ph) == plain && plain != nil)
        pw.orderOut(nil)
        func offThenOn(click doClick: Bool) -> Data? {
            AddressPrivacy.shared.apply(blur: false)
            let (qw, qh) = stage(HStack(spacing: 0) { Text("Account "); BlurredAddress(address: one); Text(" end") })
            if doClick { click(qw, NSPoint(x: qh.bounds.midX, y: qh.bounds.midY)) }
            AddressPrivacy.shared.apply(blur: true); spin(0.3)
            defer { qw.orderOut(nil) }
            return picture(qh)
        }
        let kept = offThenOn(click: true), notKept = offThenOn(click: false)
        check("click: …a click made while the setting was off is not kept: with it on again it looks as a never-clicked one does", kept != nil && kept == notKept)

        // the click is the address's alone: not passed on to the Button or the tap row it sits in (and with the blur off it is)
        func inButton(_ blur: Bool, plain: Bool) -> some View {
            let label = HStack(spacing: 0) { BlurredAddress(address: one, blur: blur); Text("   pad ") }.contentShape(Rectangle())
            return Group {
                if plain { Button { log.append("button") } label: { label }.buttonStyle(.plain) } else { Button { log.append("button") } label: { label } }
            }
        }
        func inRow(_ blur: Bool) -> some View {
            HStack(spacing: 0) { BlurredAddress(address: one, blur: blur); Text("   pad ") }.contentShape(Rectangle()).onTapGesture { log.append("row") }
        }
        func tries<V: View>(_ name: String, _ v: @autoclosure () -> V, blur: Bool, fires: String) {
            let (tw, th) = stage(v())
            let onAddress = NSPoint(x: 10 + 40, y: th.bounds.midY), onPad = NSPoint(x: th.bounds.maxX - 20, y: th.bounds.midY)
            let before = picture(th)
            log = []; click(tw, onAddress)
            let atAddress = log, changed = picture(th) != before
            log = []; click(tw, onPad)
            let atPad = log
            check("click in \(name), blur \(blur ? "on" : "off"): a click on the address \(blur ? "shows it and fires nothing around it" : "reaches the \(fires) (it is plain text)")",
                  blur ? (atAddress.isEmpty && changed) : (atAddress == [fires] && !changed), "\(atAddress) changed=\(changed)")
            check("click in \(name), blur \(blur ? "on" : "off"): a click beside the address still fires the \(fires)", atPad == [fires], "\(atPad)")
            tw.orderOut(nil)
        }
        tries("a Button", inButton(true, plain: false), blur: true, fires: "button")
        tries("a plain Button", inButton(true, plain: true), blur: true, fires: "button")
        tries("a tap row", inRow(true), blur: true, fires: "row")
        tries("a Button", inButton(false, plain: false), blur: false, fires: "button")
        tries("a plain Button", inButton(false, plain: true), blur: false, fires: "button")
        tries("a tap row", inRow(false), blur: false, fires: "row")
        // clickable: false (what a pop-up Menu's label uses): no click handling, so the click reaches the parent, and the address
        // stays blurred; `revealed` is still the caller's
        func notClickable<V: View>(_ name: String, _ v: V, fires: String) {
            let (tw, th) = stage(v)
            let onAddress = NSPoint(x: 10 + 40, y: th.bounds.midY)
            let before = picture(th)
            log = []; click(tw, onAddress)
            check("clickable: false in \(name): a click on the address fires the \(fires), and the address stays blurred", log == [fires] && picture(th) == before, "\(log)")
            tw.orderOut(nil)
        }
        notClickable("a Button", Button { log.append("button") } label: { HStack(spacing: 0) { BlurredAddress(address: one, clickable: false, blur: true); Text("   pad ") }.contentShape(Rectangle()) }, fires: "button")
        notClickable("a plain Button", Button { log.append("button") } label: { HStack(spacing: 0) { BlurredAddress(address: one, clickable: false, blur: true); Text("   pad ") }.contentShape(Rectangle()) }.buttonStyle(.plain), fires: "button")
        notClickable("a tap row", HStack(spacing: 0) { BlurredAddress(address: one, clickable: false, blur: true); Text("   pad ") }.contentShape(Rectangle()).onTapGesture { log.append("row") }, fires: "row")
        let (cw, ch) = stage(line(revealed: true))
        let cshown = picture(ch)
        let (kw, kh) = stage(HStack(spacing: 0) { Text("Account "); BlurredAddress(address: one, revealed: true, clickable: false, blur: true); Text(" end") })
        check("clickable: false: `revealed` still shows it (the caller decides)", picture(kh) != nil && picture(kh) == cshown)
        cw.orderOut(nil); kw.orderOut(nil)
        // (a pop-up Menu's label: its click opens the menu whatever a child's gesture does, so use clickable: false there. Tried
        // by hand in a scratch harness, a real NSMenu tracking can't be run in a suite: see README ▸ AddressPrivacy)
    }

    // accessibility: walk a note with an address and a Menu label; the address is masked, the rest is readable
    func labels(of element: Any, depth: Int = 0) -> [String] {
        guard depth < 14, let o = element as? NSAccessibilityProtocol else { return [] }
        var out: [String] = []
        if let l = o.accessibilityLabel(), !l.isEmpty { out.append(l) }
        if let v = o.accessibilityValue() as? String, !v.isEmpty { out.append(v) }
        for c in (o.accessibilityChildren() ?? []) { out += labels(of: c, depth: depth + 1) }
        return out
    }
    func walk<V: View>(_ v: V) -> [String] {
        MainActor.assumeIsolated {
            let host = NSHostingView(rootView: v.frame(width: 420, height: 80))
            let win = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 420, height: 80), styleMask: [.borderless], backing: .buffered, defer: true)     // never shown
            win.contentView = host
            host.layoutSubtreeIfNeeded()
            return labels(of: host)
        }
    }
    // SwiftUI builds its accessibility tree only for an assistive client (VoiceOver); a headless check has none (and the
    // process can't turn it on: AXManualAccessibility on itself is refused), so the walk of a SwiftUI view finds nothing
    // here. When the tree IS exposed (a runner with an assistive client) the walk is asserted; otherwise what the views
    // declare is (the label strings they attach, which the walk would read), and the AppKit walk below is real either way.
    AddressPrivacy.shared.apply(blur: true)
    let note = walk(HStack { Image(systemName: "exclamationmark.triangle").accessibilityLabel("Warning"); Text("Main is on "); BlurredAddress(address: one); Text(" now.") })
    let menu = walk(Menu { Button("Switch") {} } label: { HStack(spacing: 0) { Text("Account "); BlurredAddress(address: one) } })
    if !note.isEmpty {
        check("accessibility (SwiftUI walk): the address is an element of its own, 'hidden address', and nothing of it is spoken anywhere", note.contains("hidden address") && !note.contains { leaks($0, of: one) }, "\(note)")
        check("accessibility (SwiftUI walk): what is next to it stays readable (the warning, the words)", note.contains("Warning") && note.contains { $0.contains("Main is on") } && note.contains { $0.contains("now.") }, "\(note)")
        check("accessibility (SwiftUI walk): a Menu whose label holds an address: the address is masked, its words are readable", !menu.contains { leaks($0, of: one) } && (menu.contains { $0.contains("Account") } || menu.contains("hidden address")), "\(menu)")
    } else {
        check("accessibility (declared): the address view speaks 'hidden address' for every address",
              samples.allSatisfy { BlurredAddress.spoken(address: $0, blur: true) == "hidden address" })
    }
}

// accessibility, AppKit (a real walk): a container with words, an alert-style address label and a warning: the address is
// an element of its own and masked, the container and its neighbours stay readable
do {
    func labelsOf(_ element: Any, depth: Int = 0) -> [String] {
        guard depth < 8, let o = element as? NSAccessibilityProtocol else { return [] }
        var out: [String] = []
        if let l = o.accessibilityLabel(), !l.isEmpty { out.append(l) }
        if let v = o.accessibilityValue() as? String, !v.isEmpty { out.append(v) }
        for c in (o.accessibilityChildren() ?? []) { out += labelsOf(c, depth: depth + 1) }
        return out
    }
    AddressPrivacy.shared.apply(blur: true)
    let box = NSView(frame: NSRect(x: 0, y: 0, width: 400, height: 60))
    let warn = NSTextField(labelWithString: "Warning: the account may be signed out"), lead = NSTextField(labelWithString: "Main is on ")
    let addr = AddressLabel(address: one)
    for v in [warn, lead, addr] { box.addSubview(v) }
    let seen = labelsOf(box)
    check("accessibility (AppKit walk): the address is an element of its own, 'hidden address', and nothing of it is spoken anywhere", seen.contains("hidden address") && !seen.contains { leaks($0, of: one) }, "\(seen)")
    check("accessibility (AppKit walk): the container's other content stays readable (the warning, the words)", seen.contains { $0.contains("Warning") } && seen.contains { $0.contains("Main is on") }, "\(seen)")
    check("accessibility (AppKit walk): the container itself is not masked", box.accessibilityLabel() == nil || box.accessibilityLabel() == "")
}

// AppKit: AddressInk draws into any current graphics context (here an image: a Dock tile's way), AddressLabel is a view
let font = NSFont.systemFont(ofSize: 11.5)
func inkImage(_ address: String, readable: Bool, blur: Bool = true, width: CGFloat = 260, alignRight: Bool = false) -> NSImage {
    let ink = AddressInk(font: font)
    return NSImage(size: NSSize(width: width, height: 30), flipped: true) { r in
        ink.draw(address: address, readable: readable, color: .white, x: alignRight ? 250 : 10, midY: r.midY, alignRight: alignRight, blur: blur)
        return true
    }
}
let restA = inkImage(one, readable: false), restB = inkImage(two, readable: false)
check("ink: hidden, two different addresses draw exactly alike (the stand-in blurred)", restA.tiffRepresentation != nil && restA.tiffRepresentation == restB.tiffRepresentation)
check("ink: …and the hidden picture is not blank (the stand-in really draws)", lit(restA) > 100, "\(lit(restA))")
check("ink: …the same for a short and a very long address", inkImage("q@e.test", readable: false).tiffRepresentation == inkImage(long, readable: false).tiffRepresentation)
check("ink: readable it draws the address (different for two addresses, and from the stand-in)",
      inkImage(one, readable: true).tiffRepresentation != restA.tiffRepresentation && inkImage(one, readable: true).tiffRepresentation != inkImage(two, readable: true).tiffRepresentation)
let ink = AddressInk(font: font)
check("ink: the room is the stand-in's, whatever the address, while hidden; the address's own with the blur off",
      ink.room(for: one, blur: true) == ink.room && ink.room(for: long, blur: true) == ink.room && ink.room(for: "q@e.test", blur: true) == ink.room
      && ink.room(for: long, blur: false) > ink.room && ink.room(for: "q@e.test", blur: false) < ink.room)
// a readable address longer than the room is cut to it: no ink beyond the room's right edge
func inkPast(_ image: NSImage, from x: CGFloat) -> Bool {
    guard let tiff = image.tiffRepresentation, let rep = NSBitmapImageRep(data: tiff) else { return true }
    let scale = Double(rep.pixelsWide) / Double(image.size.width)
    for y in 0..<rep.pixelsHigh { for px in Int(Double(x) * scale)..<rep.pixelsWide {
        if let c = rep.colorAt(x: px, y: y)?.usingColorSpace(.genericGray), c.alphaComponent > 0.05 { return true }
    } }
    return false
}
check("ink: a revealed address longer than the room is truncated to it (nothing drawn past the room)", !inkPast(inkImage(long, readable: true), from: 10 + ink.room + 2))
check("ink: with the blur off the long address is drawn whole (past the stand-in's room)", inkPast(inkImage(long, readable: true, blur: false, width: 400), from: 10 + ink.room + 2))
check("ink: right-aligned, the hidden stand-in is the same for two addresses", inkImage(one, readable: false, alignRight: true).tiffRepresentation == inkImage(two, readable: false, alignRight: true).tiffRepresentation)
check("ink: the blurred picture has the blur's room on every side", (AddressInk.blurred(AddressText.standIn, color: .white, font: font)?.size.height ?? 0) >= ink.lineHeight + 2 * AddressInk.blurPad - 1)
ink.reset()
check("ink: reset keeps drawing the same thing", inkImage(one, readable: false).tiffRepresentation == restA.tiffRepresentation)
do {
    let capped = AddressInk(font: font)
    for i in 0..<(AddressInk.cacheLimit * 3) { _ = capped.standIn(NSColor(white: CGFloat(i) / 30, alpha: 1)) }
    check("ink: the blurred pictures kept are capped (one per colour, the oldest dropped)", capped.cached == AddressInk.cacheLimit, "\(capped.cached)")
    check("ink: …and a colour dropped is made again, the same", capped.standIn(NSColor(white: 0, alpha: 1))?.tiffRepresentation != nil && capped.cached == AddressInk.cacheLimit)
}

// AddressLabel: the alert's accessory
do {
    AddressPrivacy.shared.apply(blur: true)
    let l1 = AddressLabel(address: one), l2 = AddressLabel(address: two), longL = AddressLabel(address: long)
    func pic(_ v: NSView) -> Data? {
        guard let rep = v.bitmapImageRepForCachingDisplay(in: v.bounds) else { return nil }
        v.cacheDisplay(in: v.bounds, to: rep)
        return rep.tiffRepresentation
    }
    check("label: hidden it draws the stand-in, never any part of the address, and the same for another address",
          l1.drawnText == AddressText.standIn && l2.drawnText == AddressText.standIn && !leaks(l1.drawnText, of: one))
    check("label: its pixels hidden are the same for two addresses", pic(l1) != nil && pic(l1) == pic(l2))
    check("label: its accessibility label is 'hidden address', never the address", l1.accessibilityLabel() == "hidden address" && l1.isAccessibilityElement())
    check("label: as wide for a short, a usual and a very long address (the room is the stand-in's alone)", l1.frame.width == l2.frame.width && longL.frame.width == l1.frame.width)
    let rest = pic(l1)
    func crossing(_ t: NSEvent.EventType) -> NSEvent { NSEvent.enterExitEvent(with: t, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: 0, context: nil, eventNumber: 0, trackingNumber: 0, userData: nil)! }
    func mouse(_ t: NSEvent.EventType, at p: NSPoint) -> NSEvent { NSEvent.mouseEvent(with: t, location: p, modifierFlags: [], timestamp: 0, windowNumber: 0, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)! }
    /// A click (mouse down and up) at a point of the label (its centre unless told), as the window would send it.
    func press(_ l: AddressLabel, at p: NSPoint? = nil) {
        let at = l.convert(p ?? NSPoint(x: l.bounds.midX, y: l.bounds.midY), to: nil)
        l.mouseDown(with: mouse(.leftMouseDown, at: at)); l.mouseUp(with: mouse(.leftMouseUp, at: at))
    }
    l1.mouseEntered(with: crossing(.mouseEntered))
    check("label: the pointer entering shows nothing (hovering never reveals)", !l1.revealed && l1.drawnText == AddressText.standIn && pic(l1) == rest)
    press(l1)
    check("label: a click on it reveals the address", l1.revealed && l1.drawnText == one && pic(l1) != rest)
    press(l1)
    check("label: …a second click blurs it again", !l1.revealed && l1.drawnText == AddressText.standIn && pic(l1) == rest)
    press(l1)
    l1.mouseExited(with: crossing(.mouseExited))
    check("label: …the pointer leaving blurs it again", !l1.revealed && l1.drawnText == AddressText.standIn && pic(l1) == rest)
    press(l1, at: NSPoint(x: l1.bounds.maxX + 30, y: l1.bounds.midY))
    check("label: a click released outside it does nothing", !l1.revealed)
    check("label: with the blur on it keeps the click (the window is not dragged by it, a first click counts)",
          !l1.mouseDownCanMoveWindow && l1.acceptsFirstMouse(for: nil))
    let plainL = AddressLabel(address: one, blur: false)
    press(plainL)
    check("label: with the blur off a click changes nothing, and it passes the click on (it is plain text)",
          !plainL.revealed && plainL.drawnText == one && plainL.mouseDownCanMoveWindow && !plainL.acceptsFirstMouse(for: nil))
    // a modal alert gets no enter and exit: the label reads where the pointer is in its window (never shown here)
    let host = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 400, height: 200), styleMask: [.borderless], backing: .buffered, defer: true)
    host.contentView = NSView(frame: NSRect(x: 0, y: 0, width: 400, height: 200))
    host.contentView?.addSubview(l1)
    l1.frame.origin = NSPoint(x: 40, y: 50)
    check("label: in a window it asks for mouse moves", host.acceptsMouseMovedEvents)
    func inside(_ l: AddressLabel) -> NSPoint { l.convert(NSPoint(x: l.bounds.midX, y: l.bounds.midY), to: nil) }
    func outside(_ l: AddressLabel) -> NSPoint { l.convert(NSPoint(x: l.bounds.maxX + 40, y: l.bounds.midY), to: nil) }
    // the label's own timer keeps polling while the checks spin: its surroundings are the checks' (the window shown, key,
    // the app active, the pointer where `put` last said), so a reading by the timer agrees with the check's own
    var shown = true, key = true, active = true, modal: NSWindow? = nil, pointer: NSPoint? = nil
    l1.surroundings.shown = { _ in shown }; l1.surroundings.key = { _ in key }; l1.surroundings.appActive = { active }
    l1.surroundings.modalWindow = { modal }; l1.surroundings.pointer = { _ in pointer }
    func put(_ p: NSPoint?) { pointer = p; l1.follow(inWindow: p) }
    put(inside(l1))
    check("label: the pointer read on it shows nothing (no enter event, and hovering never reveals)", !l1.revealed && l1.drawnText == AddressText.standIn)
    press(l1)
    put(inside(l1))
    check("label: a click reveals the address, and the pointer read on it keeps it", l1.revealed && l1.drawnText == one)
    NotificationCenter.default.post(name: NSApplication.didResignActiveNotification, object: nil)
    spin(0.05)
    check("label: the app losing focus ends the reveal at once", !l1.revealed && l1.drawnText == AddressText.standIn)
    put(inside(l1))
    check("label: …and the poll doesn't take it up again while the pointer is on it (ended stays ended)", !l1.revealed)
    put(outside(l1))
    press(l1)
    check("label: …a click shows it again", l1.revealed)
    NotificationCenter.default.post(name: NSWindow.didResignKeyNotification, object: host)
    spin(0.05)
    check("label: its window losing focus ends it (and keeps it ended)", !l1.revealed); put(inside(l1)); check("label: …even when the poll reads the pointer on it", !l1.revealed)
    press(l1)
    NotificationCenter.default.post(name: NSMenu.didBeginTrackingNotification, object: nil)
    spin(0.05)
    check("label: a menu starting to track ends it", !l1.revealed)
    press(l1); put(outside(l1))
    check("label: the pointer read off it hides a shown address (no exit event comes in a modal alert)", !l1.revealed && l1.drawnText == AddressText.standIn)
    press(l1); put(nil)
    check("label: no pointer at all hides it too", !l1.revealed)

    // the poll: it runs while the label is in a window, and its readings come through swappable surroundings
    check("poll: it runs while the label is in a window", l1.isPolling)
    pointer = inside(l1)
    l1.tick()
    check("poll: shown, key and active, with the pointer on it: nothing is revealed by it", !l1.revealed)
    press(l1); l1.tick()
    check("poll: …a click shows it, and the poll keeps it while the pointer stays on it", l1.revealed)
    shown = false; l1.tick()
    check("poll: shown → hidden (a hidden app, a covered window): the reveal ends, and the poll keeps running (it resumes when shown again)", !l1.revealed && l1.isPolling)
    shown = true; l1.tick()
    check("poll: …and it stays hidden once shown again, until a click", !l1.revealed)
    press(l1); key = false; l1.tick()
    check("poll: a window that is not key ends it", !l1.revealed)
    key = true; active = false; press(l1); l1.tick()
    check("poll: nor does an app that isn't active keep it", !l1.revealed && l1.isPolling)
    active = true; press(l1); l1.tick()
    check("poll: active again, a click shows it", l1.revealed)
    modal = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 50, height: 50), styleMask: [.borderless], backing: .buffered, defer: true)
    l1.tick()
    check("poll: another window taking over the modal session stops the poll and ends the reveal", !l1.isPolling && !l1.revealed)
    modal = nil
    pointer = inside(l1)
    press(l1)
    check("poll: a click that shows the address starts the poll again when it had stopped", l1.revealed && l1.isPolling)
    pointer = outside(l1); spin(0.3)
    check("poll: …and the pointer off the label then hides it", !l1.revealed)
    press(l1)
    NotificationCenter.default.post(name: NSWindow.didChangeOcclusionStateNotification, object: host)      // host is never visible
    spin(0.1)
    check("poll: its window no longer visible (ordered out, covered) ends the reveal", !host.occlusionState.contains(.visible) && !l1.revealed)
    host.contentView?.addSubview(l1)       // moved out and in again: the poll starts anew
    l1.removeFromSuperview()
    check("poll: the label leaving its window stops the poll, and it is blurred", !l1.isPolling && !l1.revealed)
    host.contentView?.addSubview(l1)
    check("poll: put back in a window it polls again", l1.isPolling)
    NotificationCenter.default.post(name: NSWindow.willCloseNotification, object: host)
    spin(0.05)
    check("poll: its window closing stops it", !l1.isPolling && !l1.revealed)
    l1.removeFromSuperview()
    check("label: out of its window it is blurred", !l1.revealed)

    // a live label follows the app's setting: drawn again at once, its words and text recomputed, its frame unchanged
    AddressPrivacy.shared.apply(blur: true)
    let live = AddressLabel(address: one)
    host.contentView?.addSubview(live)          // (a view outside any window keeps no pending redraw)
    let width0 = live.frame.width
    live.needsDisplay = false
    AddressPrivacy.shared.apply(blur: false)
    check("live: a change of the setting redraws a live label at once", live.needsDisplay)
    check("live: …its text and its accessibility label follow (computed on each call), and its frame doesn't move",
          live.drawnText == one && live.accessibilityLabel() == one && live.frame.width == width0)
    AddressPrivacy.shared.apply(blur: true)
    check("live: …and back", live.drawnText == AddressText.standIn && live.accessibilityLabel() == "hidden address")
    press(live)
    check("live: a click shows it", live.revealed && live.drawnText == one)
    AddressPrivacy.shared.apply(blur: false); AddressPrivacy.shared.apply(blur: true)
    check("live: the setting going off and on again leaves it hidden (no reveal outlives the setting)", !live.revealed && live.drawnText == AddressText.standIn)
    let fixed = AddressLabel(address: one, blur: true)
    host.contentView?.addSubview(fixed)
    fixed.needsDisplay = false
    AddressPrivacy.shared.apply(blur: false)
    check("live: a label with a test override ignores the app's setting (same words, same text)", fixed.accessibilityLabel() == "hidden address" && fixed.drawnText == AddressText.standIn)
    AddressPrivacy.shared.apply(blur: true)
    live.removeFromSuperview(); fixed.removeFromSuperview()
    let forced = AddressLabel(address: one, blur: false)
    check("label: the test override of the setting reaches it (blur: false: the address, whole)", forced.sharp && forced.drawnText == one && forced.accessibilityLabel() == one)
    let forcedOn = AddressLabel(address: one, blur: true)
    AddressPrivacy.shared.apply(blur: false)
    check("label: …and blur: true holds whatever the app's setting is", !forcedOn.sharp && forcedOn.accessibilityLabel() == "hidden address")
    let off = AddressLabel(address: long)
    check("label: with the blur off it draws the address at rest (cut to the same room), and its label is the whole address",
          off.sharp && off.drawnText == long && off.accessibilityLabel() == long && off.frame.width == l2.frame.width)
    AddressPrivacy.shared.apply(blur: true)
}

// text that can't blur (a notification, a status item's title, an alert's text, a tooltip): the stand-in or the words, a reveal only on the app's word
do {
    let title = "Main · " + AddressText.drawn(address: one, blur: true)
    let tooltip = "Switch to " + AddressText.sentence(address: one, blur: true)
    check("plain text: a title or a notification body built from drawn(address:) holds the stand-in and nothing of the address", !leaks(title, of: one) && title.contains(AddressText.standIn))
    check("plain text: a tooltip, an alert's text and a pop-up row built from sentence(address:) hold 'hidden address' and nothing of the address", !leaks(tooltip, of: one) && tooltip == "Switch to hidden address")
    check("plain text: …and the address only when the app reveals it", ("Main · " + AddressText.drawn(address: one, revealed: true, blur: true)).contains(one))
}

print(failed == 0 ? "addressprivacy checks: \(passed) passed" : "addressprivacy checks: \(failed) FAILED, \(passed) passed")
exit(failed == 0 ? 0 : 1)
