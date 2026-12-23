// MenuRows · the model: what one account row of a menu says, apart from how it is drawn. Plain values, built by the app
// from what it already has (the account's address, whether it is the one in use, its own words); this module decides
// nothing about an account.

import Foundation

/// One account in a menu: its address (always whole, hidden or shown by AddressPrivacy when drawn), whether it is the
/// account in use (the menu's tick), and a line of the app's own words under it.
public struct MenuAccountRow: Equatable, Sendable {
    /// How the row's leading column marks it, beside the tick of the account in use.
    public enum Marker: Equatable, Sendable {
        /// Nothing (the tick alone marks the account in use).
        case none
        /// A hollow lamp: an account standing by (cl_quick's standby look).
        case hollowLamp
        /// A "+": a row that adds an account rather than naming one (`MenuAccountRow.add`).
        case plus
    }

    /// The app's words before the address, in the same line ("Sign Terminal in to "), or "".
    public var prefix: String
    /// The account's whole address. The row draws it through AddressPrivacy; it is never in a title or a spoken label
    /// while hidden.
    public var address: String
    /// The account in use: the tick in the margin, and "selected" to VoiceOver.
    public var inUse: Bool
    /// A line of the app's own words under the address ("Signed out", "Last used yesterday"); nil: none. The app's
    /// words, never an address: one that names an address anyway is drawn and spoken as "hidden address" while addresses
    /// are hidden (so are the prefix, the tag and the hint).
    public var note: String?
    /// The app's words right after the address, in the same line (" · standby"), or "".
    public var tag: String
    /// The app's word at the right of the address line while the row is lit ("Switch…"), or nil; VoiceOver's help too.
    public var hint: String?
    /// false: never lit, does nothing, drawn disabled.
    public var enabled: Bool
    /// A quieter look for an account that isn't the one in use (cl_quick's standby rows: tertiary text). It still lights
    /// and acts.
    public var dimmed: Bool
    /// The leading column's mark.
    public var marker: Marker
    /// Waiting for something (cl_quick's row while a switch or a sign-in is under way): extra-faint text, fainter than a
    /// disabled row's. It acts as `enabled` says; a waiting row is usually not enabled too.
    public var waiting: Bool

    public init(prefix: String = "", address: String, inUse: Bool, note: String? = nil,
                tag: String = "", hint: String? = nil, enabled: Bool = true, dimmed: Bool = false, marker: Marker = .none,
                waiting: Bool = false) {
        self.prefix = prefix; self.address = address; self.inUse = inUse; self.note = note; self.tag = tag
        self.hint = hint; self.enabled = enabled; self.dimmed = dimmed; self.marker = marker; self.waiting = waiting
    }

    /// A row that names no account: a "+" in the leading column and the app's words where the address would stand
    /// ("Add an account…"), with the same metrics as the account rows and a pick like theirs; `note` is a second line of
    /// the app's words under it ("Signing in…").
    public static func add(_ words: String, note: String? = nil, hint: String? = nil, enabled: Bool = true,
                           waiting: Bool = false) -> MenuAccountRow {
        var r = MenuAccountRow(prefix: words, address: "", inUse: false, note: note, hint: hint, enabled: enabled, marker: .plus,
                               waiting: waiting)
        r.isAdd = true
        return r
    }
    /// The row names no account: made by `add` and only there (never from an empty address, so an account row whose
    /// address is missing still draws and speaks the stand-in). No address to draw, hide or speak.
    public private(set) var isAdd = false
}

/// Where a row's leading mark and its address stand, so the rows line up with what's above them in the app's menu (cl_quick's
/// usage block, a profile menu's name column).
public struct MenuRowColumns: Equatable, Sendable {
    /// The mark's left edge (the tick's right edge sits just before `addressX` instead).
    public var markerX: CGFloat
    /// The address's (and the prefix's, the second line's) left edge.
    public var addressX: CGFloat
    public init(markerX: CGFloat, addressX: CGFloat) { self.markerX = markerX; self.addressX = addressX }
    /// The address's column alone: the mark stands `markerGap` before it (a 7 pt lamp and 6 pt of room), never closer to
    /// the edge than the standard 4 pt. `MenuRowColumns(addressX: 14)` is `standard`; 27 puts the mark at 14 (cl_quick).
    public init(addressX: CGFloat) { self.init(markerX: max(4, addressX - Self.markerGap), addressX: addressX) }
    /// How far the mark stands before the address when only the address's column is given.
    static let markerGap: CGFloat = 13
    /// A native menu's: the tick in the margin, the text at 14 pt.
    public static let standard = MenuRowColumns(markerX: 4, addressX: 14)
}
