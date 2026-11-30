// The MenuRows module's own checks (Checks/run.sh menurows): the module and the one it imports (AddressPrivacy), no app
// code, no window shown, no mouse, nothing written outside Checks/.work. Sample addresses only (example.com).
//
// What they prove: with addresses hidden, nothing of an address is in a row's title, its spoken words or its drawn text,
// two addresses draw the very same pixels and take the same room, a keyboard highlight never reveals the address and the
// pointer on the lit row does; the tick and "selected" for the account in use; the item's title, action, state and a
// dimmed row's silence; one line or two.

@testable import MenuRows
import AddressPrivacy
import AppKit

var failed = 0, passed = 0
func check(_ name: String, _ ok: Bool, _ detail: @autoclosure () -> String = "") {
    if ok { passed += 1 } else { failed += 1; print("FAIL \(name) \(detail())") }
}

let short = "wu@example.com", long = "zedekiah.with.a.long.name@sample-domain.example.net", other = "ines@example.org"
let uuid8 = "1a2b3c4d"
/// The pieces of an address a match could use: its local part, its domain, each word of three letters or more.
func parts(_ a: String) -> [String] {
    let at = a.firstIndex(of: "@")!
    var out = [String(a[..<at]), String(a[a.index(after: at)...])]
    out += a.split(whereSeparator: { !$0.isLetter && !$0.isNumber }).map(String.init)
    return out.filter { $0.count >= 3 && $0 != "com" }
}
func leaks(_ s: String, of a: String) -> Bool { parts(a).contains { s.contains($0) } || s.contains(String(a.prefix(1)) + "@") }

// ── the row, addresses hidden ──────────────────────────────────────────────────────────────────────────────
let lastUsed = "Last used yesterday"
func view(_ a: String, inUse: Bool = false, note: String? = nil, tag: String = "", hint: String? = nil,
          enabled: Bool = true, blur: Bool = true) -> MenuAccountRowView {
    let v = MenuAccountRowView(row: MenuAccountRow(address: a, inUse: inUse, note: note, tag: tag, hint: hint,
                                                   enabled: enabled), pick: {})
    v.blur = blur
    v.frame.size = NSSize(width: max(v.naturalWidth, 320), height: v.height)
    return v
}
let hShort = view(short, inUse: true, note: lastUsed, tag: " · in use"), hLong = view(long, note: lastUsed, tag: " · in use")
check("hidden: the title is the sentence form, the same for every account",
      hShort.title == "hidden address · in use" && hLong.title == hShort.title && !leaks(hShort.title, of: short) && !leaks(hLong.title, of: long))
check("hidden: VoiceOver's label holds nothing of the address, the note after it",
      hShort.accessibilityLabel() == "hidden address · in use, \(lastUsed)"
      && !leaks(hShort.accessibilityLabel() ?? short, of: short) && !leaks(hLong.accessibilityLabel() ?? long, of: long))
check("hidden: what is drawn is the stand-in, never the address", hShort.drawnAddress == AddressText.standIn && hLong.drawnAddress == AddressText.standIn)
check("hidden: a short and a long address take the same room and the same width (no length in it)",
      hShort.room == hLong.room && view(short).naturalWidth == view(long).naturalWidth)

// the reveal: only the pointer on the lit row
let r = view(short, hint: "Switch…")
check("reveal: at rest, not lit, not sharp", !r.lit && !r.sharp)
r.menuLit = true
check("reveal: lit by the keyboard (the arrow keys), the pointer elsewhere: still the stand-in", r.lit && !r.sharp && r.drawnAddress == AddressText.standIn)
r.pointer(true)
check("reveal: lit with the pointer on it: the address, sharp", r.sharp && r.drawnAddress == short)
r.menuLit = false
check("reveal: the pointer on it but not lit (the menu moved on): the stand-in again", !r.sharp && r.drawnAddress == AddressText.standIn)
r.pointer(false)
check("reveal: the title and spoken words stay hidden whatever the pointer does", r.title == "hidden address" && r.accessibilityLabel() == "hidden address")
let dim = view(short, enabled: false); dim.menuLit = true; dim.pointer(true)
check("reveal: a dimmed row is never lit and never reveals", !dim.lit && !dim.sharp)
let picture = view(short); picture.highlighted = true
check("reveal: drawn lit for a picture, sharp", picture.lit && picture.sharp)

// the pixels: two addresses, hidden, draw the very same row, and it isn't blank
func pixels(_ v: NSView) -> Data? {
    guard let rep = v.bitmapImageRepForCachingDisplay(in: v.bounds) else { return nil }
    v.cacheDisplay(in: v.bounds, to: rep)
    return rep.representation(using: .png, properties: [:])
}
func inked(_ v: NSView) -> Bool {
    guard let rep = v.bitmapImageRepForCachingDisplay(in: v.bounds) else { return false }
    v.cacheDisplay(in: v.bounds, to: rep)
    for x in stride(from: 0, to: rep.pixelsWide, by: 2) { for y in stride(from: 0, to: rep.pixelsHigh, by: 2) {
        if let c = rep.colorAt(x: x, y: y), c.alphaComponent > 0.05 { return true } } }
    return false
}
let p1 = view(short, inUse: true, note: lastUsed), p2 = view(long, inUse: true, note: lastUsed)
p2.frame.size = p1.frame.size
check("pixels: hidden, a short and a long address draw the very same row", pixels(p1) != nil && pixels(p1) == pixels(p2))
check("pixels: the row isn't blank", inked(p1))
let s1 = view(short, blur: false), s2 = view(other, blur: false)
s2.frame.size = s1.frame.size
check("pixels: shown, two addresses draw differently (the address is there)", pixels(s1) != pixels(s2))

// ── shown ──────────────────────────────────────────────────────────────────────────────────────────────────
let shown = view(short, tag: " · standby", blur: false)
check("shown: the title and the drawn text are the address", shown.title == "\(short) · standby" && shown.drawnAddress == short && shown.sharp)
check("shown: the room is the address's own (nothing to hide, nothing cut)", view(long, blur: false).room > view(short, blur: false).room)

// ── the tick, the item, acting ─────────────────────────────────────────────────────────────────────────────
var picks = 0
let inUseItem = MenuAccountRowView.item(MenuAccountRow(address: short, inUse: true, note: lastUsed), blur: true) { picks += 1 }
let standbyItem = MenuAccountRowView.item(MenuAccountRow(address: long, inUse: false, note: "Last used yesterday", hint: "Switch…"), blur: true) { picks += 1 }
let dimItem = MenuAccountRowView.item(MenuAccountRow(address: other, inUse: false, enabled: false), blur: true) { picks += 1 }
check("tick: the account in use is the item's .on state and 'selected' to VoiceOver; a standby account neither",
      inUseItem.state == .on && inUseItem.view?.accessibilityValue() as? String == "selected"
      && standbyItem.state == .off && standbyItem.view?.accessibilityValue() == nil)
check("item: its title is the row's sentence form, its view the row, its target the row with Return's action",
      inUseItem.title == "hidden address" && inUseItem.view is MenuAccountRowView && inUseItem.target === inUseItem.view
      && inUseItem.action == #selector(MenuAccountRowView.fire))
(standbyItem.target as? MenuAccountRowView)?.fire()
check("item: Return (the item's action) runs pick", picks == 1)
check("item: a dimmed row is disabled, has no action and does nothing",
      !dimItem.isEnabled && dimItem.action == nil && (dimItem.view as? MenuAccountRowView)?.accessibilityPerformPress() == false)
(dimItem.view as? MenuAccountRowView)?.fire()
check("item: a dimmed row's Return does nothing", picks == 1)

// one line or two
let oneLine = view(short), withNote = view(short, note: "Signed out")
check("size: one line without a note; two with one",
      withNote.height > oneLine.height && oneLine.height == MenuAccountRowView.addressLineH)
check("size: the second line's words are the note", withNote.secondLine == "Signed out" && oneLine.secondLine == nil)
check("size: compact (a native item's height for one line, under 40 pt for two)",
      oneLine.height <= 30 && withNote.height < 40, "\(oneLine.height) \(withNote.height)")

// ── review fixes: the pointer forgotten, the prefix, the standby look, the pick's order, help, hidden words, the title ──
// the pointer is never remembered: leaving the window or the menu's end drops a stand-in, and without one the row asks
// the window (none here: not on it)
let host = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 400, height: 100), styleMask: [.borderless], backing: .buffered, defer: true)
let roaming = view(short); host.contentView?.addSubview(roaming)
roaming.menuLit = true; roaming.pointer(true)
check("pointer: lit with the pointer on it (a stand-in): sharp", roaming.sharp)
roaming.removeFromSuperview()
check("pointer: the row left its window (the menu closed): the stand-in is gone, the stand-in address back",
      roaming.pointerStandIn == nil && !roaming.sharp && roaming.drawnAddress == AddressText.standIn)
let menu = NSMenu(), menuItem = MenuAccountRowView.item(MenuAccountRow(address: short, inUse: false), blur: true) {}
menu.addItem(menuItem)
let inMenu = menuItem.view as! MenuAccountRowView
inMenu.menuLit = true; inMenu.pointer(true)
check("pointer: in a menu, lit with the pointer on it: sharp", inMenu.sharp)
NotificationCenter.default.post(name: NSMenu.didEndTrackingNotification, object: menu)
RunLoop.current.run(until: Date().addingTimeInterval(0.05))
check("pointer: its menu ended tracking: nothing remembered, a later keyboard highlight shows the stand-in",
      inMenu.pointerStandIn == nil && { inMenu.menuLit = true; return !inMenu.sharp }())
let other2 = NSMenu(); let stays = view(short); stays.pointer(true)
NotificationCenter.default.post(name: NSMenu.didEndTrackingNotification, object: other2)
check("pointer: another menu's end doesn't touch the row", stays.pointerStandIn == true)
check("pointer: with no stand-in and no window, the pointer isn't on it", view(short).pointerOn == false)

// the prefix: before the address, in the title, the room and the spoken words, nothing of a hidden address
let signRow = view(short, blur: true)
let sign = MenuAccountRowView(row: MenuAccountRow(prefix: "Sign Terminal in to ", address: short, inUse: false, tag: "…"), pick: {})
sign.blur = true
check("prefix: the title and VoiceOver say it, then 'hidden address', then the tag",
      sign.title == "Sign Terminal in to hidden address…" && sign.accessibilityLabel() == "Sign Terminal in to hidden address…"
      && !leaks(sign.title, of: short))
check("prefix: the address starts after it, and the row is wider by it",
      sign.addressX > MenuRowColumns.standard.addressX && sign.naturalWidth > signRow.naturalWidth)
sign.blur = false
check("prefix: shown, the address itself after it", sign.title == "Sign Terminal in to \(short)…")

// the standby look: dimmed, a hollow lamp, the columns
let plainRow = view(short, tag: " · standby")
let dimmedRow = MenuAccountRowView(row: MenuAccountRow(address: short, inUse: false, tag: " · standby", dimmed: true, marker: .hollowLamp), pick: {})
dimmedRow.blur = true; dimmedRow.frame.size = plainRow.frame.size
check("standby look: dimmed with a hollow lamp draws differently from a plain row (and still lights and acts)",
      pixels(dimmedRow) != pixels(plainRow) && { dimmedRow.menuLit = true; return dimmedRow.lit }())
let lined = MenuAccountRowView(row: MenuAccountRow(address: short, inUse: false), columns: MenuRowColumns(markerX: 14, addressX: 27), pick: {})
lined.blur = true
check("columns: the address stands at the app's column (cl_quick's block: 27 pt), the row wider by the difference",
      lined.addressX == 27 && lined.naturalWidth == view(short).naturalWidth + 13)

// the pick runs once the menu's tracking has ended, in the default mode
var pressed = 0
let presser = MenuAccountRowView(row: MenuAccountRow(address: short, inUse: false), pick: { pressed += 1 })
presser.press()
check("press: pick doesn't run inside the press (the menu is still tracking)", pressed == 0)
let pressDeadline = Date().addingTimeInterval(1)
while pressed == 0 && Date() < pressDeadline { _ = RunLoop.current.run(mode: .default, before: Date().addingTimeInterval(0.05)) }
check("press: pick runs in the default run-loop mode, after", pressed == 1)

// VoiceOver's help: the hint
check("help: VoiceOver's help is the hint (a hidden standby row says it switches)",
      view(short, hint: "Switch…").accessibilityHelp() == "Switch…" && view(short).accessibilityHelp() == nil)

// the app's words never carry an address while hidden
let sloppy = MenuAccountRowView(row: MenuAccountRow(prefix: "Back to \(other) or ", address: short, inUse: false, note: "Was on \(long)",
                                                    tag: " · \(uuid8)", hint: "Switch to \(other)"), pick: {})
sloppy.blur = true
check("hidden words: a prefix, note, tag or hint naming an address or an id is 'hidden address' while hidden",
      !leaks(sloppy.title, of: other) && !leaks(sloppy.accessibilityLabel() ?? "", of: long) && !(sloppy.accessibilityLabel() ?? "").contains(uuid8)
      && !leaks(sloppy.accessibilityHelp() ?? "", of: other) && sloppy.secondLine == "Was on hidden address"
      && sloppy.accessibilityHelp() == "Switch to hidden address" && sloppy.title.hasSuffix(" · hidden address"), "\(sloppy.accessibilityLabel() ?? "")")
sloppy.blur = false
check("hidden words: shown, the app's words as given", sloppy.secondLine == "Was on \(long)" && sloppy.accessibilityHelp() == "Switch to \(other)")
let dated = view(short, note: "Last used 2026-11-20 at 9:41")
check("hidden words: a date is not an id, shown as given", dated.secondLine == "Last used 2026-11-20 at 9:41", dated.secondLine ?? "")
let uuid = "12345678-1234-1234-1234-123456789012"
check("hidden words: ids still hidden: a UUID of digits, a bare digit run, hex letters",
      view(short, note: "id \(uuid)").secondLine == "id hidden address" && view(short, note: "id 12345678").secondLine == "id hidden address"
      && view(short, note: "id 1a2b-3c4d").secondLine == "id hidden address")
let spaced = view(short, note: "Was\u{00A0}on\u{00A0}\(other)\nthen  \t\(uuid8)")
check("hidden words: split at any white space (no-break space, newline, tab), the spaces kept",
      spaced.secondLine == "Was\u{00A0}on\u{00A0}hidden address\nthen  \thidden address", spaced.secondLine ?? "")

// the title follows the setting
let live = MenuAccountRowView.item(MenuAccountRow(address: short, inUse: false), blur: true) {}
check("title: hidden at first", live.title == "hidden address")
(live.view as? MenuAccountRowView)?.blur = false
check("title: the item's title follows a change of the setting (refresh)", live.title == short)

// the tick and VoiceOver's words: the row's own
check("words: the tick and VoiceOver's words are the row's", MenuAccountRowView.tick == "✓" && MenuAccountRowView.selectedWord == "selected"
      && MenuAccountRowView.waitingWord == "waiting")

// ── 26.11.9: the address's size, the columns by the address, the add row, the waiting look, the keyboard's stand-in ──
let small = NSFont.menuFont(ofSize: 11.5)
func sized(_ a: String, _ f: NSFont, prefix: String = "", note: String? = nil) -> MenuAccountRowView {
    let v = MenuAccountRowView(row: MenuAccountRow(prefix: prefix, address: a, inUse: false, note: note), addressFont: f, pick: {})
    v.blur = true
    v.frame.size = NSSize(width: max(v.naturalWidth, 320), height: v.height)
    return v
}
let s11 = sized(short, small), l11 = sized(long, small), s13 = sized(short, MenuAccountRowView.font)
check("size: by default the menu's font, today's metrics",
      view(short).addressFont == MenuAccountRowView.font && view(short).lineH == MenuAccountRowView.addressLineH
      && view(short, note: "x").secondTop == MenuAccountRowView.secondLineTop)
check("size: at 11.5 pt, hidden, every address takes the same room, the stand-in's at that size",
      s11.room == l11.room && s11.room == AddressInk(font: small).room(for: short, blur: true) && s11.naturalWidth == l11.naturalWidth,
      "\(s11.room) \(l11.room)")
check("size: at 11.5 pt the room, the line, the height and the width are smaller than at the default",
      s11.room < s13.room && s11.lineH < s13.lineH && s11.height < s13.height && s11.naturalWidth < s13.naturalWidth)
let pre11 = sized(short, small, prefix: "Sign in to "), pre13 = sized(short, MenuAccountRowView.font, prefix: "Sign in to ")
check("size: the prefix is in the address's font, and the address starts after it at that size",
      pre11.addressX == MenuRowColumns.standard.addressX + MenuAccountRowView.w("Sign in to ", small) && pre11.addressX < pre13.addressX)
let two11 = sized(short, small, note: "Signed out")
check("size: the second line starts under the smaller address line, the row lower",
      two11.secondTop == two11.lineH - AddressInk.blurPad && two11.height < view(short, note: "Signed out").height)
let l11b = sized(long, small); l11b.frame.size = s11.frame.size
check("size: hidden at 11.5 pt, a short and a long address draw the very same row", pixels(s11) != nil && pixels(s11) == pixels(l11b) && inked(s11))
let smallItem = MenuAccountRowView.item(MenuAccountRow(address: short, inUse: false), addressFont: small, blur: true) {}
check("size: the item passes the font on", (smallItem.view as? MenuAccountRowView)?.addressFont == small)

check("columns: by the address alone: 14 is the standard, 27 puts the mark at 14 (cl_quick), never under 4",
      MenuRowColumns(addressX: 14) == .standard && MenuRowColumns(addressX: 27) == MenuRowColumns(markerX: 14, addressX: 27)
      && MenuRowColumns(addressX: 8).markerX == 4)

var adds = 0
let addItem = MenuAccountRowView.item(.add("Add an account…"), blur: true) { adds += 1 }
let addView = addItem.view as! MenuAccountRowView
addView.frame.size = NSSize(width: max(addView.naturalWidth, 320), height: addView.height)
check("add: its words alone in the title and VoiceOver, never 'hidden address'",
      addItem.title == "Add an account…" && addView.accessibilityLabel() == "Add an account…", addItem.title)
check("add: no address and no room; the plus in the leading column; drawn",
      addView.room == 0 && addView.drawnAddress == "" && addView.row.marker == .plus && addView.row.isAdd && inked(addView))
check("add: the same metrics as an account row (one line)", addView.height == view(short).height)
addView.fire()
check("add: Return picks it, as the others", adds == 1 && addItem.action == #selector(MenuAccountRowView.fire) && addItem.isEnabled)
let addOff = MenuAccountRowView.item(.add("Add an account…", enabled: false), blur: true) { adds += 1 }
check("add: disabled, no action and nothing done", addOff.action == nil && (addOff.view as? MenuAccountRowView)?.accessibilityPerformPress() == false && adds == 1)

/// How much ink a row puts down (the sum of its pixels' alpha): fainter text, less ink.
func inkAmount(_ v: NSView) -> Double {
    guard let rep = v.bitmapImageRepForCachingDisplay(in: v.bounds) else { return 0 }
    v.cacheDisplay(in: v.bounds, to: rep)
    var sum = 0.0
    for x in 0..<rep.pixelsWide { for y in 0..<rep.pixelsHigh { sum += Double(rep.colorAt(x: x, y: y)?.alphaComponent ?? 0) } }
    return sum
}
func styled(_ enabled: Bool, waiting: Bool) -> MenuAccountRowView {
    let v = MenuAccountRowView(row: MenuAccountRow(address: short, inUse: false, note: "Signing in", enabled: enabled, waiting: waiting), pick: {})
    v.blur = true; v.frame.size = NSSize(width: 320, height: v.height); return v
}
let waitInk = inkAmount(styled(false, waiting: true)), offInk = inkAmount(styled(false, waiting: false)), onInk = inkAmount(styled(true, waiting: false))
check("waiting: drawn fainter than a disabled row, which is fainter than a plain one, and still drawn",
      waitInk > 0 && waitInk < offInk && offInk < onInk, "\(waitInk) \(offInk) \(onInk)")
let waitItem = MenuAccountRowView.item(MenuAccountRow(address: short, inUse: false, enabled: false, waiting: true), blur: true) {}
check("waiting: acts as `enabled` says (here not)", waitItem.action == nil && !waitItem.isEnabled)

let k = view(short)
k.standInMenuLit(true)
check("keyboard: lit by the arrow keys (the stand-in), the pointer elsewhere: lit, the stand-in drawn", k.lit && !k.sharp && k.drawnAddress == AddressText.standIn)
k.pointer(true)
check("keyboard: the pointer on the lit row: sharp", k.sharp)
k.standInMenuLit(false); k.pointer(false)
check("keyboard: arrowed away, the pointer gone: nothing sharp", !k.lit && !k.sharp)
k.standInMenuLit(true)
check("keyboard: arrowed back: lit, still the stand-in (nothing remembered)", k.lit && !k.sharp && k.drawnAddress == AddressText.standIn)
k.standInMenuLit(nil)
check("keyboard: nil gives the menu's own highlight back", k.menuLit == nil && !k.lit)
k.standInMenuLit(true); k.forgetPointer()
check("keyboard: the menu's end (forgetPointer) drops the keyboard's stand-in too", k.menuLit == nil && k.pointerStandIn == nil)

// ── review of #17: the waiting word, the add row's note and flag, a waiting row that still acts ──
var waitPicks = 0
let waitOn = MenuAccountRowView.item(MenuAccountRow(address: short, inUse: false, waiting: true), blur: true) { waitPicks += 1 }
(waitOn.view as? MenuAccountRowView)?.fire()
check("waiting: enabled, it still acts, and VoiceOver says 'waiting'",
      waitPicks == 1 && waitOn.isEnabled && waitOn.view?.accessibilityValue() as? String == "waiting")
let waitInUse = MenuAccountRowView.item(MenuAccountRow(address: short, inUse: true, waiting: true), blur: true) {}
check("waiting: the account in use says 'selected, waiting'", waitInUse.view?.accessibilityValue() as? String == "selected, waiting")
check("waiting: a plain row says nothing extra", view(short).accessibilityValue() == nil)
let addWait = MenuAccountRowView.item(.add("Add an account…", note: "Signing in…", enabled: false, waiting: true), blur: true) {}
let addWaitView = addWait.view as! MenuAccountRowView
check("add: waiting with a note: the second line, 'waiting' to VoiceOver, still no address and no action",
      addWaitView.secondLine == "Signing in…" && addWaitView.accessibilityValue() as? String == "waiting"
      && addWaitView.accessibilityLabel() == "Add an account…, Signing in…" && addWaitView.room == 0 && addWait.action == nil
      && addWaitView.height == view(short, note: "x").height, addWaitView.accessibilityLabel() ?? "")
let emptyAccount = MenuAccountRowView(row: MenuAccountRow(address: "", inUse: false), pick: {})
emptyAccount.blur = true
check("add: only `add` makes an address-less row: an account row with an empty address still draws and says the stand-in",
      !emptyAccount.row.isAdd && emptyAccount.drawnAddress == AddressText.standIn && emptyAccount.title == "hidden address"
      && emptyAccount.room == s13.room)

print("menurows: \(passed) passed, \(failed) failed")
exit(failed == 0 ? 0 : 1)
