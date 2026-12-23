// AgentUsageExchange · a moment as the records write it: UTC text with the precision its source gave it. Two programs compare
// reset times exactly, and a Date holds no nanoseconds, so the text is kept and a Date is only made for showing.

import Foundation

/// "2026-12-23T09:00:00.120Z": 0 to 9 digits after the second, always UTC. Two are equal, and ordered, by the moment ("…00Z" is
/// "…00.0Z"); `text` stays as it was written.
public struct UTCInstant: Sendable, Hashable, Comparable, Codable, LosslessStringConvertible {
    public let text: String
    /// Whole seconds since 1970, rounded down, and the rest.
    private let seconds: Int, nanos: Int

    /// nil: not in the one form above, or no such moment (the 30th of February).
    public init?(_ text: String) {
        let b = Array(text.utf8)
        guard (20...30).contains(b.count), b.last == UInt8(ascii: "Z") else { return nil }
        func number(_ r: Range<Int>) -> Int? {
            b[r].reduce(Int?(0)) { n, c in n.flatMap { (0x30...0x39).contains(c) ? $0 * 10 + Int(c - 0x30) : nil } }
        }
        for (at, c) in [(4, "-"), (7, "-"), (10, "T"), (13, ":"), (16, ":")] as [(Int, Unicode.Scalar)] where b[at] != UInt8(ascii: c) { return nil }
        guard let year = number(0..<4), let month = number(5..<7), let day = number(8..<10), let hour = number(11..<13),
              let minute = number(14..<16), let second = number(17..<19), year >= 1, (1...12).contains(month),
              day >= 1, day <= Self.days(in: month, of: year), hour < 24, minute < 60, second < 60 else { return nil }
        var nanos = 0
        if b.count > 20 {
            guard b[19] == UInt8(ascii: "."), b.count > 21, let part = number(20..<(b.count - 1)) else { return nil }
            nanos = (b.count - 21..<9).reduce(part) { n, _ in n * 10 }
        }
        self.text = text
        self.nanos = nanos
        seconds = Self.days(year, month, day) * 86_400 + hour * 3600 + minute * 60 + second
    }

    /// The nearest microsecond, which is what a Date of our time holds. nil: not a moment in the years 1 to 9999.
    public init?(_ date: Date) {
        let t = date.timeIntervalSince1970
        guard t.isFinite, t >= -62_135_596_800, t < 253_402_300_799 else { return nil }
        var whole = Int(t.rounded(.down)), micros = Int(((t - t.rounded(.down)) * 1e6).rounded())
        if micros == 1_000_000 { whole += 1; micros = 0 }
        func two(_ n: Int, _ width: Int = 2) -> String { String(repeating: "0", count: max(0, width - String(n).count)) + String(n) }
        let day = Int((Double(whole) / 86_400).rounded(.down)), left = whole - day * 86_400
        let (y, m, d) = Self.civil(day)
        var fraction = micros == 0 ? "" : "." + two(micros, 6)
        while fraction.hasSuffix("0") { fraction.removeLast() }
        text = "\(two(y, 4))-\(two(m))-\(two(d))T\(two(left / 3600)):\(two(left / 60 % 60)):\(two(left % 60))\(fraction)Z"
        seconds = whole; nanos = micros * 1000
    }

    /// The nearest Date, for showing it and for adding time to it.
    public var date: Date { Date(timeIntervalSince1970: Double(seconds) + Double(nanos) / 1e9) }
    public var description: String { text }

    public static func == (a: UTCInstant, b: UTCInstant) -> Bool { a.seconds == b.seconds && a.nanos == b.nanos }
    public func hash(into h: inout Hasher) { h.combine(seconds); h.combine(nanos) }
    public static func < (a: UTCInstant, b: UTCInstant) -> Bool { (a.seconds, a.nanos) < (b.seconds, b.nanos) }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.singleValueContainer()
        guard let i = UTCInstant(try c.decode(String.self)) else { throw DecodingError.dataCorruptedError(in: c, debugDescription: "not an instant") }
        self = i
    }
    public func encode(to encoder: any Encoder) throws { var c = encoder.singleValueContainer(); try c.encode(text) }

    // MARK: the calendar (Gregorian throughout, as the contract's)

    private static func days(in month: Int, of year: Int) -> Int {
        month == 2 ? (year % 4 == 0 && (year % 100 != 0 || year % 400 == 0) ? 29 : 28) : [4, 6, 9, 11].contains(month) ? 30 : 31
    }

    /// Days since 1970-01-01 (the year taken to begin in March, so a leap day is its last).
    private static func days(_ year: Int, _ month: Int, _ day: Int) -> Int {
        let y = month <= 2 ? year - 1 : year, era = y / 400, inEra = y - era * 400
        let inYear = (153 * (month + (month > 2 ? -3 : 9)) + 2) / 5 + day - 1
        return era * 146_097 + inEra * 365 + inEra / 4 - inEra / 100 + inYear - 719_468
    }

    private static func civil(_ days: Int) -> (Int, Int, Int) {
        let z = days + 719_468, era = z / 146_097, inEra = z - era * 146_097
        let y = (inEra - inEra / 1460 + inEra / 36_524 - inEra / 146_096) / 365
        let inYear = inEra - (365 * y + y / 4 - y / 100), m = (5 * inYear + 2) / 153
        let month = m < 10 ? m + 3 : m - 9
        return (y + era * 400 + (month <= 2 ? 1 : 0), month, inYear - (153 * m + 2) / 5 + 1)
    }
}
