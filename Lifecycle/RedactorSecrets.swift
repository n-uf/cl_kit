// AppLifecycle · the redactor's first step: what opens a door, by the form it is written in.
//
// One cursor goes over the text once. A name of a secret, a flag or a header hands what follows it to one reader of values, which
// decides at the value's first byte how it is quoted; the quotes stay and what is between them goes. A value is read once: a name
// inside it starts nothing new, which keeps the whole linear.

import Foundation

/// The words that make a name a secret's.
enum SecretWords {
    /// At the end of a name, with nothing before them needed.
    static let last = ["token", "key", "secret", "password", "passphrase", "passwd", "pwd", "credential", "credentials", "creds", "jwt"]
    /// Anywhere in a name.
    static let anywhere = ["secret", "secrets", "password", "passwords", "passphrase", "passwd", "pwd", "credential", "credentials", "creds", "jwt", "apikey"]
    /// At the end of a longer name: "auth: ok" alone says how something went.
    static let lastOfMore = ["auth", "pat", "pass"]
    /// Anywhere in a flag's name.
    static let flag = anywhere + lastOfMore + ["key", "token", "bearer", "cookie", "private"]
}

extension RedactorScan {
    private static let prefixes = ["sk", "pk", "rk", "ghp", "gho", "ghs", "ghu", "ghr", "github_pat"].map { Array($0.utf8) }
    private static let accessKeys = ["AKIA", "ASIA", "ABIA", "ACCA"].map { Array($0.utf8) }
    private static let begin = Array("-----BEGIN ".utf8), end = Array("-----END ".utf8)
    /// What may follow a quote that closes a value, or a bracket that closes what the value is in.
    private static let closers = ByteSet(",;:)]}>.")
    private static let shellEnds = ByteSet(",;|&)]}<>")
    /// What follows the "}", the "," or the "." that ends a value without quotes.
    private static let afterCloser = ByteSet(",;)]}>\"'\\"), afterItem = ByteSet(")]}\"'\\"), afterDot = ByteSet(",;)]}\"'")

    mutating func scanStructure() {
        var i = 0
        while i < b.count {
            steps += 1
            switch b[i] {
            case .dash: i = dashes(i)
            case .colon where at(i + 1) == .slash && at(i + 2) == .slash: url(i); i += 3
            case .colon, .equals: assignment(i); i += 1
            case .slash, .tilde: i = path(i)
            case let c where c.isLetter && !(at(i - 1).isAlnum || at(i - 1) == .underscore): i = word(i)
            default: i += 1
            }
        }
    }

    // MARK: keys with a known start

    /// A key by its start, a signed token of two parts at least, or what follows "Bearer". Gives where to go on.
    private mutating func word(_ i: Int) -> Int {
        if let e = prefixedKey(i) { add(i, e, .key); steps += e - i; return e }
        if b[i] == UInt8(ascii: "e"), i >= partialTokenUntil, let (e, parts) = signedToken(i) {
            steps += e - i
            if parts > 1 { add(i, e, .key); return e }
            partialTokenUntil = e
        }
        for scheme in ["bearer", "basic"] where begins(i, scheme) && at(i + scheme.utf8.count).isBlank {
            var v = i + scheme.utf8.count
            while v < b.count, b[v].isBlank { v += 1 }
            let e = plainEnd(v, isFlag: false)
            steps += v - i
            // (after a placeholder, only what is written right on to it: a "/x" there is what an earlier redaction left)
            if let p = placeholderEnd(v) { if p < e, b[p].isAlnum { add(v, e, .key) } } else if at(v).isRun, isLong(v..<e) { add(v, e, .key) }
        }
        return i + 1
    }

    /// 6 characters or more, a placeholder being one: what was found in a value doesn't make it longer.
    private mutating func isLong(_ r: Range<Int>) -> Bool {
        var j = r.lowerBound, n = 0
        while j < r.upperBound, n < 6 { j = placeholderEnd(j) ?? j + 1; n += 1 }
        steps += n
        return n > 5
    }

    private func prefixedKey(_ i: Int) -> Int? {
        func tokenEnd(_ from: Int) -> Int {
            var e = from
            while e < b.count, b[e].isToken { e += 1 }
            return e
        }
        func starts(_ p: [UInt8]) -> Bool { i + p.count < b.count && b[i..<(i + p.count)].elementsEqual(p) }
        for p in Self.prefixes where starts(p) && (b[i + p.count] == .dash || b[i + p.count] == .underscore) {
            let e = tokenEnd(i + p.count + 1)
            if e - i - p.count > 6 { return e }
        }
        if begins(i, "xox"), at(i + 3).isLower, at(i + 4) == .dash {
            let e = tokenEnd(i + 5)
            if e - i > 10 { return e }
        }
        if i + 20 <= b.count, Self.accessKeys.contains(where: starts), b[(i + 4)..<(i + 20)].allSatisfy({ $0.isUpper || $0.isDigit }), !at(i + 20).isAlnum {
            return i + 20
        }
        return nil
    }

    /// "eyJ…", and its other parts after a dot each.
    func signedToken(_ i: Int) -> (end: Int, parts: Int)? {
        guard at(i) == UInt8(ascii: "e"), at(i + 1) == UInt8(ascii: "y"), at(i + 2) == UInt8(ascii: "J"), at(i + 3).isToken else { return nil }
        var e = i + 3, parts = 1
        while true {
            while e < b.count, b[e].isToken { e += 1 }
            guard at(e) == .dot, at(e + 1).isToken else { return (e, parts) }
            e += 1; parts += 1
        }
    }

    // MARK: flags and armoured blocks

    /// At a run of dashes: an armoured block to its end, or a flag that names a secret with its value.
    private mutating func dashes(_ i: Int) -> Int {
        let name = skip(.dash, from: i)
        if name - i == 5, b[i...].starts(with: Self.begin) {
            var e = i + Self.begin.count
            while e < b.count, b[e].isUpper || b[e].isDigit || b[e] == .space { e += 1 }
            steps += e - name
            if b[e...].starts(with: Self.begin.prefix(5)) {
                while e < b.count, !(b[e] == .dash && b[e...].starts(with: Self.end)) { e += 1 }
                if e < b.count {
                    e += Self.end.count
                    while e < b.count, !b[e].isLineEnd, !(b[e] == .dash && b[e...].starts(with: Self.begin.prefix(5))) { e += 1 }
                    e = skip(.dash, from: e)
                }
                steps += e - i
                add(i, e, .key)
                return e
            }
        }
        // a flag stands on its own: dashes inside a name begin none, nor do those in a flag's name that was read already (its words are
        // that flag's, but a key in it is still to be found: the cursor goes on right after the dashes)
        guard name - i >= 2, i >= flagUntil, !(at(i - 1) < 0x80 ? at(i - 1).isName : isWord(before: i)), !isPlaceholder(before: i) else { return name }
        var e = name
        while e < b.count, b[e].isName { e += 1 }
        steps += e - name
        flagUntil = e
        guard isSecret(name..<e, isFlag: true) else { return name }
        var v = e
        if at(e) == .equals {
            v += 1
        } else {
            // (a list of arguments: "--password", "…")
            if at(v).isQuote, let next = afterComma(v + 1) { v = next } else { v = afterBlanks(v) }
            guard v > e, !(at(v) == .dash && at(v + 1) == .dash) else { return name }
        }
        value(v, isFlag: true)
        return name
    }

    private mutating func afterComma(_ i: Int) -> Int? {
        var j = skip(.space, from: i)
        guard at(j) == .comma else { return nil }
        j += 1
        let from = j
        while j < b.count, b[j].isBlank { j += 1 }
        steps += j - from
        return j
    }

    /// After spaces, and one line end at most.
    private mutating func afterBlanks(_ i: Int) -> Int {
        var j = i
        func spaces() { while at(j) == .space || at(j) == .tab { j += 1 } }
        spaces()
        if at(j) == .cr, at(j + 1) == .newline { j += 1 }
        if at(j) == .newline { j += 1; spaces() }
        steps += j - i
        return j
    }

    // MARK: named values

    /// At "=" or ":": the name before it, and if that is a secret's, a cookie's or a sign-in header's, the value after it.
    private mutating func assignment(_ i: Int) {
        guard i >= credentialsUntil else { return }
        // (inside a value that was read, with nothing between the sign and what follows it)
        if i + 1 < quotedUntil, !b[i + 1].isBlank, b[i + 1] != .equals, b[i + 1] != .colon, b[i + 1] != .greater { return }
        // back over blanks and what closes the name: "name" , 'name', \"name\", ["name"]
        var e = i
        while e > 0, b[e - 1] == .space || b[e - 1] == .tab { e -= 1 }
        if at(e - 1) == .bracketEnd, at(e - 2).isQuote { e -= 1 }
        let isQuoted = at(e - 1).isQuote
        if isQuoted { e -= 1; while at(e - 1) == .backslash { e -= 1 } }
        var s = e
        while s > 0, b[s - 1].isName { s -= 1 }
        steps += i - s
        guard s < e else { return }
        let isCookie = (begins(e - 6, "cookie") || begins(e - 7, "cookies")) && isAny(lastWord(s..<e), of: ["cookie", "cookies"]), isHeader = begins(e - 13, "authorization") && e - s >= 13
        guard isCookie || isHeader || isSecret(s..<e, isFlag: false) else { return }
        var v = i + 1
        while v < i + 3, at(v) == .equals || at(v) == .colon || at(v) == .greater { v += 1 }
        let sameLine = v
        v = afterBlanks(v)
        if b[sameLine..<v].contains(where: \.isLineEnd) {
            // (the next line may be another name with its own value)
            var n = v
            while n < b.count, b[n].isName { n += 1 }
            steps += n - v
            if at(n) == .colon || (at(n) == .equals && at(n + 1) != .equals && !ends(n + 1, or: ByteSet(""))) { return }
        }
        // a folder: PWD=/… is where a program was
        if isAny(s..<e, of: ["pwd", "oldpwd"]), at(v) == .slash || at(v) == .tilde { return }
        if isHeader { header(v, from: s) } else if isCookie, b[i] == .colon, !isOpen(v) { line(v, from: s) } else { value(v, isFlag: false) }
    }

    /// The part of a name after its last "-", "_", "." or small letter before a capital one.
    mutating func lastWord(_ r: Range<Int>) -> Range<Int> {
        var s = r.upperBound
        defer { steps += r.upperBound - s }
        while s > r.lowerBound, b[s - 1].isAlnum || b[s - 1] >= 0x80 {
            s -= 1
            if s > r.lowerBound, b[s].isUpper, b[s - 1].isLower { break }
        }
        return s..<r.upperBound
    }

    mutating func isSecret(_ name: Range<Int>, isFlag: Bool) -> Bool {
        steps += name.count
        guard name.count > 2 else { return false }
        if SecretWords.last.contains(where: { name.count >= $0.utf8.count && begins(name.upperBound - $0.utf8.count, $0) }) { return true }
        if !isFlag {
            let last = lastWord(name)
            if last.lowerBound > name.lowerBound, isAny(last, of: SecretWords.lastOfMore) { return true }
        }
        // each word of it: cut at "-", "_", ".", and between a small and a capital letter, or two capitals and a small one
        var s = name.lowerBound
        for i in name {
            let isCut = !(b[i].isAlnum || b[i] >= 0x80), next = i + 1
            let ends = next == name.upperBound || (b[i].isLower && b[next].isUpper) || (b[i].isUpper && b[next].isUpper && next + 1 < name.upperBound && b[next + 1].isLower)
            guard isCut || ends else { continue }
            if isAny(s..<(isCut ? i : next), of: isFlag ? SecretWords.flag : SecretWords.anywhere) { return true }
            s = next
        }
        return false
    }

    /// "Authorization: scheme what-goes".
    private mutating func header(_ v: Int, from name: Int) {
        guard v >= quotedUntil, !isOpen(v) else { return value(v, isFlag: false) }
        // (inside a value that was read to a blank, the scheme ends where that did)
        let e = v < plainUntil ? plainUntil : plainEnd(v, isFlag: false)
        guard at(e) == .space, b[v..<e].allSatisfy(\.isToken) else { return value(v, isFlag: false) }
        let t = skip(.space, from: e)
        if t == b.count || b[t].isLineEnd { return value(v, isFlag: false) }
        if isAny(v..<e, of: ["bearer", "basic"]) { value(t, isFlag: false) } else { line(t, from: name) }
    }

    /// A header's value goes to the end of its line, or of the quotes the whole header is in.
    private mutating func line(_ v: Int, from name: Int) {
        guard v < b.count, v >= quotedUntil else { return }
        var e = v
        if at(name - 1).isQuote {
            var level = 0
            while at(name - 2 - level) == .backslash { level += 1 }
            e = quoteEnd(b[name - 1], level, from: v).end
        } else {
            while e < b.count, !b[e].isLineEnd { e += 1 }
            steps += e - v
        }
        add(v, e, .key)
        quotedUntil = max(quotedUntil, e)
    }

    // MARK: the reader of values

    /// A quote that opens at `i`, plain, escaped (\") or the shell's ($'): which one, how many backslashes, where its inside begins.
    private mutating func opening(_ i: Int) -> (quote: UInt8, level: Int, inside: Int)? {
        if at(i).isQuote { return (b[i], 0, i + 1) }
        if at(i) == .dollar, at(i + 1).isQuote { return (b[i + 1], 0, i + 2) }
        // (no more than 7 are looked at: this is asked at each of a long row of them)
        var level = 0
        while level < 8, at(i + level) == .backslash { level += 1 }
        steps += level
        let q = i + level
        return level > 0 && level < 8 && level & (level + 1) == 0 && at(q).isQuote ? (b[q], level, q + 1) : nil
    }

    private mutating func isOpen(_ i: Int) -> Bool { opening(i) != nil || at(i) == .bracket || at(i) == .brace }

    private mutating func value(_ v: Int, isFlag: Bool) {
        guard v < b.count, v >= quotedUntil else { return }
        if b[v] == .bracket { return list(v) }
        if b[v] == .brace { _ = object(v); return }
        if let open = opening(v) { quoted(v, open); return }
        guard v >= plainUntil else { return }
        var e = plainEnd(v, isFlag: isFlag)
        // "token: Bearer …": both words
        if at(e) == .space, isAny(v..<e, of: ["bearer", "basic"]) { e = plainEnd(skip(.space, from: e), isFlag: isFlag) }
        add(v, e, .key)
        plainUntil = e
    }

    /// Where a quote ends: its inside, what follows it, and whether it is closed. A backslash before a quote counts by how many there
    /// are: at level 0 (") an odd number escapes it; at level 1 (\") one of every four closes and three don't. A quote with fewer
    /// than it takes closes what is around the value. One that isn't closed goes to the end of its line.
    private mutating func quoteEnd(_ quote: UInt8, _ level: Int, from: Int) -> (end: Int, after: Int, isClosed: Bool) {
        var j = from, slashes = 0, lineEnd: Int?
        defer { steps += j - from }
        let isHopeless = level == 0 && from >= earliestUnclosedPos[quote] ?? .max
        while j < b.count {
            let c = b[j]
            if c == .backslash {
                slashes += 1
            } else {
                if c == quote {
                    let rest = slashes % (2 * (level + 1))
                    if rest == level {
                        // over a line's end only when it looks like an end: a cut-off line's quote would else be closed by the next one that opens
                        if let lineEnd {
                            let last = j - 1 - level, isPadding = at(last) == .equals && endsBase64(last, from: from)
                            if !ends(j + 1, or: Self.closers) || (!isPadding && ByteSet("{[(=:,").contains(at(last))) { return (lineEnd, lineEnd, false) }
                            // (both at once, "…key=": what is before the quote goes, and what follows it is read as that name's value)
                            if isPadding, at(last - 1) != .equals, endsSecretName(last, from: from) { return (j - level, j - level, false) }
                        }
                        return (j - level, j + 1, true)
                    }
                    if rest < level || rest % 2 == 0 { let e = lineEnd ?? j - slashes; return (e, e, true) }
                }
                if c.isLineEnd, lineEnd == nil {
                    lineEnd = j
                    if isHopeless { return (j, j, false) }
                }
                slashes = 0
            }
            j += 1
        }
        if level == 0 { earliestUnclosedPos[quote] = min(from, earliestUnclosedPos[quote] ?? .max) }
        return (lineEnd ?? j, lineEnd ?? j, false)
    }

    /// Whether the "=" at `i` is base64's padding, not a name's: a second one, or one that ends a line of nothing but base64.
    private mutating func endsBase64(_ i: Int, from: Int) -> Bool {
        var s = i
        while s > from, b[s - 1] == .equals { s -= 1 }
        let e = s
        while s > from, b[s - 1].isRun { s -= 1 }
        let run = s
        while s > from, b[s - 1] == .space || b[s - 1] == .tab { s -= 1 }
        steps += i - s
        return run < e && (e < i || s == from || b[s - 1].isLineEnd)
    }

    private mutating func endsSecretName(_ i: Int, from: Int) -> Bool {
        var s = i
        while s > from, b[s - 1].isName { s -= 1 }
        steps += i - s
        return isSecret(s..<i, isFlag: false)
    }

    /// A quoted value, with what a shell joins to it: 'a'\''b', 'a'"'"'b', "a"'b'. The outer quotes stay when it ends as it began.
    private mutating func quoted(_ v: Int, _ open: (quote: UInt8, level: Int, inside: Int)) {
        var (end, p, isClosed) = quoteEnd(open.quote, open.level, from: open.inside)
        var isWhole = true, isJoined = false
        while isClosed, p < b.count {
            if let next = opening(p), next.level == open.level, isJoined || !ends(next.inside, or: Self.closers) {
                (end, p, isClosed) = quoteEnd(next.quote, next.level, from: next.inside)
                isWhole = isClosed && next.quote == open.quote
            } else if ends(p, or: Self.shellEnds) || (Self.closers.contains(b[p]) && ends(p + 1, or: Self.closers)) || (opening(p) != nil && !isEscaped(p)) {
                break
            } else {
                p += b[p] == .backslash && p + 1 < b.count && !b[p + 1].isLineEnd ? 2 : 1
                steps += 1
                end = p; isWhole = false
            }
            isJoined = true
        }
        add(isWhole ? open.inside : v, end, .key)
        quotedUntil = max(quotedUntil, p)
    }

    /// The shell's \' or \" outside quotes, with more of the word after it.
    private func isEscaped(_ i: Int) -> Bool { at(i) == .backslash && at(i + 1).isQuote && !ends(i + 2, or: Self.closers) }

    /// A value without quotes: to a blank, whatever is in it, but for what closes or follows it in a list ("}", ", name=").
    private mutating func plainEnd(_ v: Int, isFlag: Bool) -> Int {
        var j = v, depth = 0
        defer { steps += j - v }
        scan: while j < b.count, !b[j].isBlank {
            if let e = placeholderEnd(j) { j = e; continue }
            switch b[j] {
            case .backslash where at(j + 1) == .space: j += 1
            case .backslash, .quote, .apostrophe, .backtick:
                // one or more quotes, escaped or not, close what is around when nothing of the value follows them
                var after = j, hasQuote = false
                while after < b.count, b[after] == .backslash || b[after] == .backtick || b[after].isQuote { hasQuote = hasQuote || b[after] != .backslash; after += 1 }
                if hasQuote, j > v, ends(after, or: Self.closers) { break scan }
                j = after - 1
            case .greater: if ends(j + 1, or: Self.closers) { break scan }
            case .less: if at(j + 1) == .slash { break scan }
            case .bracket, .brace, UInt8(ascii: "("): depth += 1
            case .bracketEnd, .braceEnd, UInt8(ascii: ")"):
                if depth > 0 { depth -= 1 } else if ends(j + 1, or: Self.afterCloser) { break scan }
            case .comma, .ampersand, UInt8(ascii: ";"):
                if ends(j + 1, or: Self.afterItem) { break scan }
                if !isFlag, startsAssignment(j + 1) { break scan }
            case .dot, .colon: if ends(j + 1, or: Self.afterDot) { break scan }
            default: break
            }
            j += 1
        }
        return min(j, b.count)
    }

    /// A list's values, each on its own, over as many lines as it takes: ["…", "…"].
    private mutating func list(_ v: Int) {
        var p = v + 1, depth = 1
        func next() { while p < b.count, b[p].isBlank { p += 1 } }
        while depth > 0 {
            next()
            guard p < b.count else { break }
            switch b[p] {
            case .comma: p += 1; continue
            case .bracket: depth += 1; p += 1; continue
            case .bracketEnd: depth -= 1; p += 1; continue
            case .brace: p = object(p)
            default:
                if let open = opening(p) {
                    quoted(p, open)
                    p = max(quotedUntil, p + 1)
                } else {
                    let s = p
                    while p < b.count, b[p] != .comma, b[p] != .bracketEnd, !b[p].isLineEnd { p += 1 }
                    add(s, p, .key)
                }
            }
            next()
            if at(p) != .comma, at(p) != .bracketEnd { break }
        }
        steps += p - v
        quotedUntil = max(quotedUntil, p)
    }

    /// A secret that is an object goes whole, between its braces; one cut off, to the end. A brace in quotes, either kind and escaped
    /// as they opened (", \"), is a value's.
    private mutating func object(_ v: Int) -> Int {
        var j = v + 1, depth = 1, slashes = 0, quote: UInt8?, level = 0
        while j < b.count {
            switch b[j] {
            case .quote, .apostrophe:
                if quote == nil { quote = b[j]; level = slashes } else if quote == b[j], slashes % (2 * (level + 1)) == level { quote = nil }
            case .newline: quote = nil
            case .brace where quote == nil: depth += 1
            case .braceEnd where quote == nil: depth -= 1
            default: break
            }
            if depth == 0 { break }
            slashes = b[j] == .backslash ? slashes + 1 : 0
            j += 1
        }
        steps += j - v
        add(v + 1, j, .key)
        quotedUntil = max(quotedUntil, min(j + 1, b.count))
        return min(j + 1, b.count)
    }

    // MARK: URLs

    /// At "://": what stands before the last "@" of the host's part goes, the host stays.
    private mutating func url(_ i: Int) {
        let start = i + 3
        guard start >= credentialsUntil, at(i - 1).isAlnum else { return }
        var e = start, last: Int?, colon: Int?
        func isEnd(_ j: Int) -> Bool {
            let c = b[j]
            return c.isBlank || c == .quote || c == .less || c == .greater || c == .backtick
                || (c == .apostrophe && ends(j + 1, or: Self.closers)) || (c == .backslash && (at(j + 1).isQuote || at(j + 1) == .slash))
        }
        while e < b.count {
            if let p = placeholderEnd(e) { e = p; continue }
            if isEnd(e) || b[e] == .slash || b[e] == UInt8(ascii: "?") || b[e] == UInt8(ascii: "#") { break }
            if b[e] == .at { last = e }
            if b[e] == .colon, colon == nil { colon = e }
            e += 1
        }
        steps += e - start
        // no port after the colon: a password with a "/", "?" or "#" in it
        if last == nil, let colon, b[start] != .bracket, start >= noCredentialsUntil, !b[(colon + 1)..<e].allSatisfy(\.isDigit) {
            var j = e
            while j < b.count, !isEnd(j) { if b[j] == .at { last = j }; j += 1 }
            steps += j - e
            if last == nil { noCredentialsUntil = j }
        }
        if let last { add(start, last, .credentials); credentialsUntil = last; e = max(e, last + 1) }
        authorities.append(start..<e)
        // and on over its path, to a blank, a quote, "?" or "#"; a later URL inside one that was read ends where that did
        guard e >= (urlPaths.last?.upperBound ?? 0) else { return }
        var j = e
        while j < b.count {
            if let p = placeholderEnd(j) { j = p; continue }
            if b[j] == UInt8(ascii: "?") || b[j] == UInt8(ascii: "#") || (isEnd(j) && !(b[j] == .backslash && at(j + 1) == .slash)) { break }
            j += 1
        }
        steps += j - e
        urlPaths.append(start..<j)
    }
}

/// A text with one layer of escapes taken off, JSON's (\/, \", \\, \n, \u002f) and a URL's (%2F), and where each byte of it came
/// from: `source` has one entry more than `bytes`, so that a span's end maps too. What was already found is left as it is.
struct DecodedSlice {
    var bytes: [UInt8] = []
    var source: [Int] = []

    /// Nil when there is nothing to take off. The bytes looked at for it are added to `steps`.
    init?(_ raw: [UInt8], except found: [RedactSpan], steps: inout Int) {
        let first = raw.firstIndex { $0 == .backslash || $0 == .percent }
        steps += first ?? raw.count
        guard first != nil else { return nil }
        steps += raw.count
        var i = 0, next = 0, isChanged = false
        bytes.reserveCapacity(raw.count); source.reserveCapacity(raw.count + 1)
        func hex(_ from: Int, _ n: Int) -> UInt32? {
            guard from + n <= raw.count else { return nil }
            var v: UInt32 = 0
            for c in raw[from..<(from + n)] {
                guard c.isHex else { return nil }
                v = v << 4 | UInt32(c.isDigit ? c - 48 : c.lower - 87)
            }
            return v
        }
        while i < raw.count {
            while next < found.count, found[next].end <= i { next += 1 }
            var out = [raw[i]], length = 1
            if next < found.count, found[next].start <= i {
                // as it is
            } else if raw[i] == .percent, let v = hex(i + 1, 2), v >= 0x20 || v == 0x0A, v != 0x7F {
                out = [UInt8(v)]; length = 3
            } else if raw[i] == .backslash, i + 1 < raw.count {
                switch raw[i + 1] {
                case .slash, .quote, .apostrophe, .backslash: out = [raw[i + 1]]; length = 2
                case UInt8(ascii: "n"), UInt8(ascii: "r"): out = [.newline]; length = 2
                case UInt8(ascii: "t"): out = [.tab]; length = 2
                case UInt8(ascii: "u"): if let v = hex(i + 2, 4), v >= 0x20, let s = Unicode.Scalar(v) { out = Array(String(s).utf8); length = 6 }
                default: break
                }
            }
            isChanged = isChanged || length > 1
            for c in out { bytes.append(c); source.append(i) }
            i += length
        }
        guard isChanged else { return nil }
        source.append(raw.count)
    }
}
