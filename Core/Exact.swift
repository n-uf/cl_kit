// ProfileCore · exact amounts: a decimal number kept as it was written, digit for digit.
//
// The usage contract writes quantities as decimal text ("0.070", "123456789012345678.123456789012345678901234567890"). A
// Double would round them, so an amount is carried, compared and saved here as its text; `approximate` is for drawing only.

import Foundation

/// A decimal number of any length: an optional "-", digits, and an optional "." with digits after it. No exponent, no "+", no
/// spaces. Two are equal, and ordered, by value ("1.5" is "1.50", "-0" is "0"); `text` stays as it was written.
public struct ExactDecimal: Sendable, Hashable, Comparable, Codable, LosslessStringConvertible {
    /// The number exactly as it was written.
    public let text: String
    /// The value's own digits: the whole part without leading zeros, the fraction without trailing ones.
    private let whole: String, fraction: String
    /// Below zero ("-0" isn't).
    public let isNegative: Bool

    /// nil: not a decimal number as above.
    public init?(_ text: String) {
        var rest = Substring(text)
        let minus = rest.first == "-"
        if minus { rest.removeFirst() }
        let parts = rest.split(separator: ".", maxSplits: 1, omittingEmptySubsequences: false)
        guard let w = parts.first, parts.allSatisfy({ p in !p.isEmpty && p.utf8.allSatisfy { $0 >= 0x30 && $0 <= 0x39 } }) else { return nil }
        self.text = text
        whole = String(w.drop { $0 == "0" })
        fraction = parts.count == 2 ? String(parts[1].reversed().drop { $0 == "0" }.reversed()) : ""
        isNegative = minus && !(whole.isEmpty && fraction.isEmpty)
    }

    public init(_ value: Int) {
        text = String(value); isNegative = value < 0
        whole = value == 0 ? "" : String(value.magnitude); fraction = ""
    }

    public var description: String { text }
    public var isZero: Bool { whole.isEmpty && fraction.isEmpty }

    /// The nearest Double, for drawing a bar or a rounded number; never saved, compared or added up.
    public var approximate: Double { Double(text) ?? 0 }

    public static func == (a: ExactDecimal, b: ExactDecimal) -> Bool {
        a.isNegative == b.isNegative && a.whole == b.whole && a.fraction == b.fraction
    }

    public func hash(into h: inout Hasher) { h.combine(isNegative); h.combine(whole); h.combine(fraction) }

    public static func < (a: ExactDecimal, b: ExactDecimal) -> Bool {
        if a.isNegative != b.isNegative { return a.isNegative }
        return a.isNegative ? smaller(b, a) : smaller(a, b)
    }

    /// Whether `a` is closer to zero than `b`: the longer whole part is the larger; of one length, the digits in order (a
    /// fraction that is the start of the other's is the smaller).
    private static func smaller(_ a: ExactDecimal, _ b: ExactDecimal) -> Bool {
        if a.whole.utf8.count != b.whole.utf8.count { return a.whole.utf8.count < b.whole.utf8.count }
        if a.whole != b.whole { return a.whole.utf8.lexicographicallyPrecedes(b.whole.utf8) }
        return a.fraction.utf8.lexicographicallyPrecedes(b.fraction.utf8)
    }

    /// As text, the contract's form. A JSON number is refused: a decoder may already have rounded it.
    public init(from decoder: Decoder) throws {
        let c = try decoder.singleValueContainer()
        let s = try c.decode(String.self)
        guard let d = ExactDecimal(s) else { throw DecodingError.dataCorruptedError(in: c, debugDescription: "not a decimal number") }
        self = d
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.singleValueContainer()
        try c.encode(text)
    }
}
