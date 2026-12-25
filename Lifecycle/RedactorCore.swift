// AppLifecycle · the redactor: takes what names a person or opens a door out of a text.
//
// No regular expressions, and the text is never changed while it is read. Every rule looks at the same bytes and only says
// "from here to there is a key"; spans that overlap become one, from the first start to the last end, under the most telling
// kind; the output is written once. So no rule can break what another one needs, and nothing of an overlap is left over.
//
//   1. structure   RedactorSecrets (named values, flags, headers, URLs, keys with a known start), RedactorPaths
//   2. entities    RedactorEntities (long ids, addresses, IPs, names), outside what 1 found
//   3. once more   on the text with one layer of JSON or URL escapes taken off, each find mapped back to the bytes it came from
//
// Each step is linear in the text's length: `steps` counts the bytes looked at, and a test holds it to a multiple of that.

import Foundation

/// Takes what names a person or opens a door out of a text: addresses, ids, keys, the home folder and the user's name. When in
/// doubt it takes out more: a report that lost a harmless word can still be read, one that kept a key can't be called back.
public struct Redactor: Sendable {
    /// The user's home folder and short name, and any other words to take out (an organisation's name, a profile's).
    public var home: String { didSet { identity = ResolvedIdentity(home: home, user: user, names: names) } }
    public var user: String { didSet { identity = ResolvedIdentity(home: home, user: user, names: names) } }
    public var names: [String] { didSet { identity = ResolvedIdentity(home: home, user: user, names: names) } }
    private var identity: ResolvedIdentity

    public init(home: String = NSHomeDirectory(), user: String = NSUserName(), names: [String] = []) {
        self.home = home; self.user = user; self.names = names
        identity = ResolvedIdentity(home: home, user: user, names: names)
    }

    public func redact(_ text: String) -> String { redactWithStepCount(text).output }

    /// The redacted text, and how many bytes were looked at for it.
    func redactWithStepCount(_ text: String) -> (output: String, steps: Int) {
        let raw = Array(text.utf8)
        var scan = RedactorScan(raw, identity)
        scan.run()
        var spans = RedactSpan.union(scan.spans), steps = scan.steps
        if let slice = DecodedSlice(raw, except: spans, steps: &steps) {
            var inner = RedactorScan(slice.bytes, identity)
            inner.run()
            spans = RedactSpan.union(spans + inner.spans.map { RedactSpan(slice.source[$0.start], slice.source[$0.end], $0.kind) })
            steps += inner.steps
        }
        guard !spans.isEmpty else { return (text, steps + raw.count) }
        var out: [UInt8] = [], from = 0
        out.reserveCapacity(raw.count)
        for s in spans {
            out += raw[from..<s.start]
            out += s.kind.placeholder.utf8
            from = s.end
        }
        out += raw[from...]
        return (String(decoding: out, as: UTF8.self), steps + raw.count)
    }
}

/// What a span is, the least telling first: where spans overlap, the last of them names the whole.
enum RedactionKind: Int, Sendable, CaseIterable {
    /// The slashes a path begins with, where they are more than one: they say no more than one does.
    case slashes
    case name
    /// One part of a signed token, cut off from the others. Below `id`: "eyJ" may as well stand in the middle of base64.
    case truncatedKey
    case id, ip, address, home, path, credentials, key

    var placeholder: String {
        switch self {
        case .slashes: "/"
        case .name: "<name>"
        case .truncatedKey, .key: "<key>"
        case .id: "<id>"
        case .ip: "<ip>"
        case .address: "<address>"
        case .home: "~"
        case .path: "<path>"
        case .credentials: "<credentials>"
        }
    }

    /// The placeholders in angle brackets, as they stand in a text that was redacted before.
    static let literals = Set(allCases.map(\.placeholder)).filter { $0.hasPrefix("<") }.map { Array($0.utf8) }
}

struct RedactSpan: Equatable, Sendable {
    var start: Int, end: Int, kind: RedactionKind
    init(_ start: Int, _ end: Int, _ kind: RedactionKind) { self.start = start; self.end = end; self.kind = kind }

    /// In order, and no two overlapping: those that did are one, from the first start to the last end.
    static func union(_ spans: [RedactSpan]) -> [RedactSpan] {
        var out: [RedactSpan] = []
        for s in spans.sorted(by: { ($0.start, -$0.end) < ($1.start, -$1.end) }) where s.start < s.end {
            guard let last = out.last, s.start < last.end else { out.append(s); continue }
            out[out.count - 1].end = max(last.end, s.end)
            if s.kind.rawValue > last.kind.rawValue { out[out.count - 1].kind = s.kind }
        }
        return out
    }
}

/// Words to find whatever their case and however their accents are written (one character, or a letter and its mark).
struct Needle: Sendable {
    let scalars: [UInt32]
    init(_ text: String) { scalars = text.decomposedStringWithCanonicalMapping.unicodeScalars.flatMap(Self.fold) }

    static func fold(_ s: Unicode.Scalar) -> [UInt32] {
        s.isASCII ? [UInt32(UInt8(ascii: s).lower)] : String(s).lowercased().decomposedStringWithCanonicalMapping.unicodeScalars.map(\.value)
    }
}

/// The home folder in each way a text may have it, and the names, worked out once.
struct ResolvedIdentity: Sendable {
    let homes: [Needle], names: [Needle]
    /// The bytes a name can begin with, and those after the first slash of a path that RedactorPaths knows.
    let nameStarts: ByteSet, rootStarts: ByteSet

    init(home: String, user: String, names: [String]) {
        // as given and its links resolved; with and without the /private that the system's /tmp, /var and /etc lead to; with and
        // without the data volume that / shows the folders of
        let data = "/System/Volumes/Data"
        var all = Set<String>()
        for var h in [home, (home as NSString).resolvingSymlinksInPath] {
            while h.count > 1, h.hasSuffix("/") { h.removeLast() }
            if h.hasPrefix(data + "/") { h.removeFirst(data.count) }
            guard h.count > 1, h.hasPrefix("/") else { continue }
            var forms = [h]
            for top in ["/tmp/", "/var/", "/etc/"] {
                if h.hasPrefix(top) { forms.append("/private" + h) }
                if h.hasPrefix("/private" + top) { forms.append(String(h.dropFirst("/private".count))) }
            }
            for f in forms { all.insert(f); all.insert(data + f) }
        }
        homes = all.sorted { ($1.count, $0) < ($0.count, $1) }.map(Needle.init)
        var seen = Set<[UInt32]>()
        self.names = (names + [user]).filter { $0.count > 1 }.map(Needle.init).filter { seen.insert($0.scalars).inserted }
            .sorted { $0.scalars.count > $1.scalars.count }
        nameStarts = Self.starts("", self.names.map { $0.scalars[...] })
        rootStarts = Self.starts("UhSVo", homes.map { $0.scalars.dropFirst() })
    }

    private static func starts(_ more: String, _ words: [ArraySlice<UInt32>]) -> ByteSet {
        var out = ByteSet(more)
        for first in words.compactMap(\.first) {
            if let c = UInt8(exactly: first), c < 0x80 { out.insert(c); out.insert(c.upper) }
        }
        // (an accented letter may be one character here and two there)
        if words.contains(where: { $0.contains { $0 >= 0x80 } }) { for c in UInt8(0x80)...0xFF { out.insert(c) } }
        return out
    }
}

/// A set of bytes, asked in one step.
struct ByteSet: Sendable {
    private var bits: (UInt64, UInt64, UInt64, UInt64) = (0, 0, 0, 0)
    init(_ text: String) { for c in text.utf8 { insert(c) } }

    mutating func insert(_ c: UInt8) {
        let bit = UInt64(1) << UInt64(c & 63)
        switch c >> 6 { case 0: bits.0 |= bit; case 1: bits.1 |= bit; case 2: bits.2 |= bit; default: bits.3 |= bit }
    }

    func contains(_ c: UInt8) -> Bool {
        let bit = UInt64(1) << UInt64(c & 63)
        switch c >> 6 { case 0: return bits.0 & bit != 0; case 1: return bits.1 & bit != 0; case 2: return bits.2 & bit != 0; default: return bits.3 & bit != 0 }
    }
}

extension UInt8 {
    static let tab: UInt8 = 9, newline: UInt8 = 10, cr: UInt8 = 13, space: UInt8 = 32, quote: UInt8 = 34, dollar: UInt8 = 36, percent: UInt8 = 37
    static let ampersand: UInt8 = 38, apostrophe: UInt8 = 39, plus: UInt8 = 43, comma: UInt8 = 44, dash: UInt8 = 45, dot: UInt8 = 46, slash: UInt8 = 47
    static let colon: UInt8 = 58, less: UInt8 = 60, equals: UInt8 = 61, greater: UInt8 = 62, at: UInt8 = 64, bracket: UInt8 = 91, backslash: UInt8 = 92
    static let bracketEnd: UInt8 = 93, underscore: UInt8 = 95, backtick: UInt8 = 96, brace: UInt8 = 123, braceEnd: UInt8 = 125, tilde: UInt8 = 126

    var isDigit: Bool { self &- 48 < 10 }
    var isUpper: Bool { self &- 65 < 26 }
    var isLower: Bool { self &- 97 < 26 }
    var isLetter: Bool { (self | 32) &- 97 < 26 }
    var isAlnum: Bool { isLetter || isDigit }
    var isBlank: Bool { self == .space || self &- 9 < 5 }
    var isLineEnd: Bool { self == .newline || self == .cr }
    var isQuote: Bool { self == .quote || self == .apostrophe }
    var isHex: Bool { isDigit || (self | 32) &- 97 < 6 }
    /// What a key with a known start is made of.
    var isToken: Bool { isAlnum || self == .underscore || self == .dash }
    /// What a name before "=" or ":" is made of, in any script.
    var isName: Bool { isToken || self == .dot || self >= 0x80 }
    /// What base64 is made of, either alphabet.
    var isRun: Bool { isToken || self == .plus || self == .slash || self == .equals }
    var lower: UInt8 { isUpper ? self | 32 : self }
    var upper: UInt8 { isLower ? self & ~32 : self }
}

/// One reading of one text. The rules are in the other files; here are the text, what was found, and what they all ask.
struct RedactorScan {
    let b: [UInt8]
    let identity: ResolvedIdentity
    var spans: [RedactSpan] = []
    /// The bytes looked at so far.
    var steps = 0
    /// Up to where a named value was read, by its quotes or to a blank: a name inside it has nothing to add.
    var quotedUntil = 0, plainUntil = 0
    /// Up to where URLs were read: their credentials, a "@" looked for in vain; and each one's host with what stands before it.
    var credentialsUntil = 0, noCredentialsUntil = 0
    var authorities: [Range<Int>] = []
    /// Each URL from its host to the end of its path, in order, and the first of them that a run of base64 may still stand in.
    var urlPaths: [Range<Int>] = [], nextURLPath = 0
    /// Where a quote first had no end: one that begins later has none either.
    var earliestUnclosedPos: [UInt8: Int] = [:]
    /// The same for a path's quotes, which end with their line: up to where each was looked for in vain.
    var unclosedPathQuoteUntil: [UInt8: Int] = [:]
    /// Up to where a flag's name was read, a run of base64 past a key in it, and what may be an address's host.
    var flagUntil = 0, runUntil = 0, hostUntil = 0
    /// Where the address's host that ends at `hostUntil` ends without the dots and backslashes after it.
    var hostEnd = 0
    var partialTokenUntil = 0
    private var folds: [UInt32: [UInt32]] = [:]

    init(_ bytes: [UInt8], _ identity: ResolvedIdentity) { b = bytes; self.identity = identity }

    mutating func run() {
        scanStructure()
        scanEntities()
    }

    /// (What is a placeholder and no more stays the one it is.)
    mutating func add(_ start: Int, _ end: Int, _ kind: RedactionKind) {
        if start < end, placeholderEnd(start) != end { spans.append(RedactSpan(start, end, kind)) }
    }

    /// The byte at `i`; 0 before the text and after it.
    func at(_ i: Int) -> UInt8 { i >= 0 && i < b.count ? b[i] : 0 }

    /// Nothing, a blank or one of `more` at `i`.
    func ends(_ i: Int, or more: ByteSet) -> Bool { i >= b.count || b[i].isBlank || more.contains(b[i]) }

    /// After any number of `c`, each of them counted.
    mutating func skip(_ c: UInt8, from i: Int) -> Int {
        var j = i
        while j < b.count, b[j] == c { j += 1 }
        steps += j - i
        return j
    }

    /// The end of a placeholder an earlier redaction left at `i`.
    func placeholderEnd(_ i: Int) -> Int? {
        guard at(i) == .less else { return nil }
        for p in RedactionKind.literals where i + p.count <= b.count && b[i..<(i + p.count)].elementsEqual(p) { return i + p.count }
        return nil
    }

    /// Whether a placeholder ends right before `i`: it stands for the name or the word that was there.
    func isPlaceholder(before i: Int) -> Bool {
        at(i - 1) == .greater && RedactionKind.literals.contains { $0.count <= i && b[(i - $0.count)..<i].elementsEqual($0) }
    }

    /// Whether the bytes are that word, given in small letters, whatever their case.
    func equals(_ r: Range<Int>, _ word: String) -> Bool {
        r.count == word.utf8.count && zip(b[r], word.utf8).allSatisfy { $0.lower == $1 }
    }

    func isAny(_ r: Range<Int>, of words: [String]) -> Bool { words.contains { equals(r, $0) } }

    /// Whether the text goes on with that at `i`, whatever its case.
    func begins(_ i: Int, _ word: String) -> Bool { i >= 0 && i + word.utf8.count <= b.count && equals(i..<(i + word.utf8.count), word) }

    /// "name=" or "name:" at `i`: what stands before it is over.
    mutating func startsAssignment(_ i: Int) -> Bool {
        var j = i
        while j < b.count, b[j].isToken || b[j] == .dot { j += 1 }
        steps += j - i
        return j > i && (at(j) == .equals || at(j) == .colon)
    }

    /// The character at `i`, and how many bytes it takes; a byte that begins none counts as one.
    func scalar(_ i: Int) -> (Unicode.Scalar, Int) {
        let c = b[i], length = c < 0xC0 ? 1 : c < 0xE0 ? 2 : c < 0xF0 ? 3 : 4
        guard length > 1, i + length <= b.count else { return (Unicode.Scalar(c < 0x80 ? c : 0), 1) }
        var v = UInt32(c) & (0x7F >> UInt32(length))
        for k in 1..<length { v = v << 6 | UInt32(b[i + k] & 0x3F) }
        return (Unicode.Scalar(v) ?? Unicode.Scalar(0), length)
    }

    /// Whether a letter, a digit or a letter's mark ends right before `i`, or begins at it.
    func isWord(before i: Int) -> Bool {
        guard i > 0 else { return false }
        if b[i - 1] < 0x80 { return b[i - 1].isAlnum }
        var j = i - 1
        while j > 0, i - j < 4, b[j] & 0xC0 == 0x80 { j -= 1 }
        return Self.isWord(scalar(j).0)
    }

    func isWord(at i: Int) -> Bool { i < b.count && (b[i] < 0x80 ? b[i].isAlnum : Self.isWord(scalar(i).0)) }

    private static func isWord(_ s: Unicode.Scalar) -> Bool {
        switch s.properties.generalCategory {
        case .uppercaseLetter, .lowercaseLetter, .titlecaseLetter, .modifierLetter, .otherLetter, .decimalNumber, .letterNumber, .otherNumber,
             .nonspacingMark, .spacingMark, .enclosingMark: true
        default: false
        }
    }

    /// The end of the needle at `i`. A slash in it is any number of them here.
    mutating func end(of needle: Needle, at i: Int) -> Int? {
        var p = i, k = 0
        while k < needle.scalars.count {
            guard p < b.count else { return nil }
            if b[p] < 0x80 {
                guard UInt32(b[p].lower) == needle.scalars[k] else { return nil }
                if b[p] == .slash { p = skip(.slash, from: p) } else { p += 1; steps += 1 }
                k += 1
                continue
            }
            let (s, length) = scalar(p)
            let folded = folds[s.value] ?? Needle.fold(s)
            folds[s.value] = folded
            guard k + folded.count <= needle.scalars.count, needle.scalars[k..<(k + folded.count)].elementsEqual(folded) else { return nil }
            p += length; k += folded.count; steps += length
        }
        // (a mark after it makes its last letter another one)
        if p < b.count, b[p] >= 0x80, [.nonspacingMark, .spacingMark, .enclosingMark].contains(scalar(p).0.properties.generalCategory) { return nil }
        return p
    }
}
