# MenuRows

One account row for a menu bar menu, shared by cl_quick and cl_audit: the account's address (through AddressPrivacy), a
line of the app's own words under it, and the tick for the account in use. It imports AddressPrivacy only (and Apple's
Foundation and AppKit), holds no rule of its own, names no app and never logs; nothing of ours imports it. Swift 6
language mode, macOS 13. (Its usage line, `MenuUsageLine`, and `MenuRowWords` went in 26.11.10: no app used them.)

Built by `scripts/modules.sh` (`kit_build_menurows OUT`, after `kit_build_privacy` into the same OUT; link with
`kit_menurows_link OUT` placed before `kit_privacy_link`'s flags). `Checks/run.sh menurows` is its suite (lint first).

## The row

```
  ✓ Sign Terminal in to abcdefghijkl@mnopqrst.com…        the address line: the stand-in blurred at rest
  ○ abcdefghijkl@mnopqrst.com · standby          Switch…  a dimmed standby row, lit: the hint at the right
    Last used yesterday                                   the app's note, smaller
```

- **The address.** Always whole. While addresses are hidden (the app's setting, `AddressPrivacy.shared.blur`) it is
  AddressPrivacy's one fixed stand-in, blurred, the same for every account, and sharp only while the menu lights the row
  **and** the pointer is on it, as the window says at that moment: only the pointer on the row reveals it (resting or
  moving); a keyboard highlight or type-ahead alone lights the row but never does, and nothing is remembered once the
  menu closes or scrolls. Its room is the stand-in's whatever the address, so nothing moves on a reveal and an address's
  length is never in the tag's position.
- **Shown by a click instead.** `revealTrigger: .click` (on the view and on `item`): the pointer on the row shows nothing but a
  hand over the blurred address; a click on it shows it and the menu stays open. It is hidden again when the pointer leaves the
  address, the row's light goes, the menu closes or the pointer is cut off. A click on an address that reads already, or anywhere
  else on the row, Return and VoiceOver's press do the row's action. An app needs no view of its own around the row for this.
- **Words.** `prefix` before the address and `tag` after it (smaller), the `hint` at the right while lit, a `note` under
  it: all the app's words. The app's rule is to put no address in them; while addresses are
  hidden, any word in them that is an address or an account id is drawn and spoken as `hidden address` anyway (a date such
  as 2026-11-20 is not an id; words split at any white space, the spaces kept).
- **Title and VoiceOver.** The item's title (type-ahead) and VoiceOver's label are the sentence form: `hidden address` in
  the address's place, with the prefix and tag, then the second line. The hint is VoiceOver's help. The account in use is
  the item's `.on` state, the tick before the address (in the margin by default), and "selected" to VoiceOver
  (`MenuAccountRowView.tick`, `.selectedWord`).
- **The standby look.** `dimmed: true` draws the row in tertiary text (it still lights and acts); `marker: .hollowLamp`
  puts a hollow lamp in the leading column. `MenuRowColumns` sets where the mark and the address stand (`standard`: the
  tick in the margin, the text at 14 pt; cl_quick's block lines its address up at 27 pt). `MenuRowColumns(addressX:)`
  gives the address's column alone and puts the mark 13 pt before it (never under 4 pt): 14 is `standard`, 27 cl_quick's.
- **The waiting look.** `waiting: true` draws the text fainter than a disabled row's (cl_quick's row while a switch or a
  sign-in is under way); the row acts as `enabled` says, usually not. VoiceOver says "waiting" (`MenuAccountRowView.waitingWord`).
- **The address's size.** `addressFont:` on the view and on `item` (default `MenuAccountRowView.font`, the menu's): the
  address and the prefix are drawn in it, and the stand-in, the room, the line's height and the width follow it, so at one
  size every hidden address takes the same room (cl_quick: 11.5 pt, its in-use line's). The tag, the hint and the second
  line keep the small font.
- **A row with no account.** `MenuAccountRow.add("Add an account…")`: a "+" in the leading column and the words where the
  address would stand, the same metrics, a pick like the others; its title and VoiceOver say the words alone; `note:`
  adds a second line. Only `add` makes such a row (`isAdd`): an account row with an empty address still draws the stand-in.
- **Compact.** One line, two with a note (under 40 pt); a native item's highlight; no stripe on any edge.
- **Acting.** A click closes the menu, then runs `pick` in the default run-loop mode once the menu's tracking has ended;
  Return runs it at once, VoiceOver's press as a click. A disabled row (`enabled: false`) is never lit and does nothing.
- **The setting.** A menu builds its rows each time it opens, so they follow the setting. A row kept across a change calls
  `refresh()` (setting `blur` does it): the item's title, the size and the picture follow.

```swift
import MenuRows

let row = MenuAccountRow(address: "wu@example.com", inUse: true)
menu.addItem(MenuAccountRowView.item(row) {})                               // the account in use: nothing to do

let standby = MenuAccountRow(address: "zedekiah@example.com", inUse: false, note: "Last used yesterday",
                             tag: " · standby", hint: "Switch…", dimmed: true, marker: .hollowLamp)
menu.addItem(MenuAccountRowView.item(standby, columns: MenuRowColumns(markerX: 14, addressX: 27)) { [weak self] in
    self?.openSwitch(to: standby.address)
})

let signIn = MenuAccountRow(prefix: "Sign Terminal in to ", address: "wu@example.com", inUse: false, tag: "…")
menu.addItem(MenuAccountRowView.item(signIn) { [weak self] in self?.signTerminalIn() })
```

The app keeps what is its own: which accounts are listed and in what order, its words, what a pick does, and its setting
(`AddressPrivacy.shared.apply(blur:)`). For tests and pictures every row takes `blur:` (an override of the setting) and
`highlighted` (drawn lit with the pointer on it); `pointer(_:)` stands in for the mouse and `standInMenuLit(_:)` for the menu's
keyboard highlight (nil: the real ones), so an app can check that arrowing away and back reveals nothing. Both stand-ins
are dropped when the row leaves its window or its menu closes.

Files: `MenuAccountRow.swift` (the model: `MenuAccountRow` with its `Marker`, and `MenuRowColumns`; Foundation),
`MenuAccountRowView.swift` (the view and its menu item; AppKit, AddressPrivacy).
