import Foundation
import Testing
@testable import ProfileCore

/// A generator that gives the same numbers each run (SplitMix64), so a failure can be run again.
struct Seeded: RandomNumberGenerator {
    var state: UInt64
    init(_ seed: UInt64) { state = seed }
    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
}

@Suite struct ExactDecimalTests {
    @Test func keepsWhatWasWritten() throws {
        for t in ["0", "-0", "0.070", "4.20", "100", "-12.50", "007.10", "123456789012345678.123456789012345678901234567890"] {
            let d = try #require(ExactDecimal(t))
            #expect(d.text == t && d.description == t)
            #expect(try JSONDecoder().decode(ExactDecimal.self, from: JSONEncoder().encode(d)).text == t)
        }
    }

    @Test func refusesWhatIsNoDecimal() {
        for t in ["", "-", ".", "1.", ".5", "+1", "1e3", "1,5", " 1", "1 ", "--1", "1.2.3", "٣", "NaN", "inf", "0x10"] { #expect(ExactDecimal(t) == nil, "\(t)") }
        // a JSON number may have been rounded on its way here already
        #expect(throws: DecodingError.self) { try JSONDecoder().decode([ExactDecimal].self, from: Data("[4.2]".utf8)) }
    }

    @Test func comparesByValue() throws {
        func d(_ s: String) throws -> ExactDecimal { try #require(ExactDecimal(s)) }
        #expect(try d("1.5") == d("1.50") && d("-0") == d("0.000") && d("01") == d("1") && d("1.5").hashValue == d("1.500").hashValue)
        #expect(try d("-0").isNegative == false && d("0.00").isZero && !d("0.01").isZero)
        // a Double can't tell these two apart
        let a = try d("9007199254740993"), b = try d("9007199254740992")
        #expect(a != b && b < a && a.approximate == b.approximate)
        #expect(ExactDecimal(Int.min).text == String(Int.min) && ExactDecimal(0) == ExactDecimal("0"))
    }

    /// The order is that of whole numbers with the same number of places, for any signs, lengths and padding.
    @Test func orderIsThatOfWholeNumbers() throws {
        var g = Seeded(1)
        func written(_ units: Int, places: Int) -> String {
            let digits = String(units.magnitude), padded = String(repeating: "0", count: max(0, places + 1 - digits.count)) + digits
            let cut = padded.index(padded.endIndex, offsetBy: -places)
            var s = String(padded[..<cut]) + (places > 0 ? "." + padded[cut...] : "")
            if places > 0, Bool.random(using: &g) { s += String(repeating: "0", count: Int.random(in: 0...3, using: &g)) }
            if Bool.random(using: &g) { s = "0" + s }
            return (units < 0 ? "-" : "") + s
        }
        for _ in 0..<5000 {
            let places = Int.random(in: 0...6, using: &g), range = [9, 1200, 5_000_000].randomElement(using: &g)!
            let x = Int.random(in: -range...range, using: &g), y = Bool.random(using: &g) ? x : Int.random(in: -range...range, using: &g)
            let a = try #require(ExactDecimal(written(x, places: places))), b = try #require(ExactDecimal(written(y, places: places)))
            #expect((a < b) == (x < y) && (a == b) == (x == y) && (a > b) == (x > y), "\(a) \(b)")
        }
    }
}
