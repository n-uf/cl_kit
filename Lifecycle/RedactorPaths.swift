// AppLifecycle · the redactor's folders: a home folder becomes "~", and below it, on another volume or among the projects, only a
// name everybody has is left ("~/Documents/<path>").
//
// Any number of slashes is one. A path in quotes ends with them. One without may hold blanks, so it is read on over the words that
// follow it, until something says the sentence has gone on: punctuation, a line's end, one of `prose`, what the system says of
// an error, a ratio (3/4), a pair (read/write), a flag, or another path.

import Foundation

enum PathWords {
    /// The words of a sentence that are no part of a folder's name.
    static let prose = ["is", "are", "was", "were", "be", "been", "has", "have", "had", "and", "or", "but", "not", "no", "in", "on", "at", "to", "for", "from", "with",
                        "by", "of", "as", "if", "than", "then", "that", "this", "it", "ok", "failed", "fails", "error", "errors", "denied", "full", "missing", "exists",
                        "exist", "found", "ready", "done", "now", "after", "before", "when", "while", "because", "cannot", "can", "can't", "could", "couldn't", "will",
                        "did", "didn't", "does", "doesn't", "isn't", "wasn't", "there", "here", "into", "via"]
    /// What the system says of an error, by its first words.
    static let errors = ["permission denied", "operation not ", "operation timed ", "no such file", "no space left", "not a directory", "is a directory", "file exists",
                         "file name too long", "resource busy", "resource temporarily", "input/output error", "read-only file system", "directory not empty",
                         "too many open files", "bad file descriptor", "device not configured", "cross-device link", "disk quota exceeded"]
    static let pairs = ["input/output", "read/write", "yes/no", "on/off", "true/false", "http/1.0", "http/1.1", "http/2", "http/3", "and/or", "i/o", "n/a"]
    /// The names in a home folder that say nothing of whose it is.
    static let shared = Set(["Documents", "Desktop", "Downloads", "Library", "Projects", "Developer", "Code", "Work", "Pictures", "Movies", "Music", "Public",
                             "Applications", "Sites", "tmp", "src", ".config", ".local", ".cache", ".ssh", ".gnupg", ".zshrc", ".zshenv", ".zprofile", ".bashrc",
                             ".bash_profile", ".profile", ".gitconfig", ".npmrc", ".viminfo", ".claude", ".claude-work"].map { Array($0.utf8) })
}

extension RedactorScan {
    private static let closers = ByteSet(",;:)]}>.|\"'`")
    private static let openers = ByteSet("/~\"'`)]}<"), wordStarts = ByteSet("([.+#_$!@")

    /// At a slash or a "~": a path from a place it knows. Gives where to go on.
    mutating func path(_ i: Int) -> Int {
        if b[i] == .tilde {
            guard at(i + 1) == .slash else { return i + 1 }
            return belowHome(i + 1, quoted: quotesEnd(i))
        }
        // (from the first of its slashes on: a quote before them is the path's)
        let next = skip(.slash, from: i)
        guard identity.rootStarts.contains(at(next)) else { return next }
        for home in identity.homes {
            guard let e = end(of: home, at: i) else { continue }
            let quoted = quotesEnd(i)
            guard e == b.count || b[e] == .slash || e == quoted || nameEnd(e, quoted: nil) == e else { continue }
            // (in quotes a blank goes on with the folder's name)
            let homeEnd = quoted.map { nameEnd(e, quoted: $0) } ?? e
            add(i, homeEnd, .home)
            return belowHome(homeEnd, quoted: quoted)
        }
        if let u = follows(i, "System", "Volumes", "Data", "Users") ?? follows(i, "Users") ?? follows(i, "home") {
            let quoted = quotesEnd(i)
            var e = nameEnd(u, quoted: quoted)
            guard e > u else { return u }
            // a first and a last name, when the path goes on after them
            if quoted == nil, at(e) == .space, at(e + 1).isUpper || at(e + 1) >= 0x80 {
                let second = nameEnd(e + 1, quoted: nil)
                if second > e + 1, at(second) == .slash, !isSentence(e + 1, wordEnd(e + 1)) { e = second }
            }
            add(i, e, .home)
            return belowHome(e, quoted: quoted)
        }
        // (the data volume's own folder names nobody)
        if let v = follows(i, "System", "Volumes") { return v - 1 }
        if let v = follows(i, "Volumes") ?? follows(i, "opt", "projects") {
            let quoted = quotesEnd(i)
            guard nameEnd(v, quoted: quoted) > v else { return v }
            if next - i > 1 { add(i, next, .slashes) }
            return redactPath(v, quoted: quoted)
        }
        return next
    }

    /// After "~": the first name stays when everybody has it, and in .claude one file's; the rest goes.
    private mutating func belowHome(_ i: Int, quoted: Int?) -> Int {
        guard at(i) == .slash, i != quoted else { return i }
        let first = skip(.slash, from: i), e = nameEnd(first, quoted: quoted)
        guard e > first else { return first }
        let isLonger = goesOn(e, quoted: quoted), below = skip(.slash, from: e)
        let isDeeper = at(e) == .slash && e != quoted && nameEnd(below, quoted: quoted) > below
        guard !isLonger, PathWords.shared.contains(Array(b[first..<e])) else {
            // (one letter alone names nobody)
            let isLetter = b[first..<e].count { $0 & 0xC0 != 0x80 } < 2 && at(e) != .slash && !isLonger
            return isLetter ? e : redactPath(first, quoted: quoted)
        }
        guard isDeeper else { return e }
        if equals(first..<e, ".claude") {
            let file = nameEnd(below, quoted: quoted), after = skip(.slash, from: file)
            let isFolder = at(file) == .slash && file != quoted && nameEnd(after, quoted: quoted) > after
            if !isFolder, !goesOn(file, quoted: quoted) { return below }
        }
        return redactPath(below, quoted: quoted)
    }

    private mutating func redactPath(_ i: Int, quoted: Int?) -> Int {
        var e = quoted ?? wordEnd(i)
        while quoted == nil, at(e) == .space {
            let w = skip(.space, from: e), end = wordEnd(w)
            guard end > w, !isSentence(w, end) else { break }
            e = end
        }
        add(i, e, .path)
        return e
    }

    /// Whether the name that ended at `i` has more words, the last with a slash after it: "Booking.com Invoices/…".
    private mutating func goesOn(_ i: Int, quoted: Int?) -> Bool {
        guard quoted == nil else { return false }
        var e = i
        for _ in 0..<4 {
            guard at(e) == .space else { return false }
            let w = skip(.space, from: e), end = nameEnd(w, quoted: nil)
            guard end > w, !isSentence(w, wordEnd(w)) else { return false }
            if at(end) == .slash { return true }
            e = end
        }
        return false
    }

    // MARK: where names end

    /// The folders at `i`, each after any number of slashes, and those after the last: where the next name begins.
    private mutating func follows(_ i: Int, _ names: StaticString...) -> Int? {
        var p = i
        for name in names {
            guard at(p) == .slash else { return nil }
            p = skip(.slash, from: p)
            let end = p + name.utf8CodeUnitCount
            guard end <= b.count, UnsafeBufferPointer(start: name.utf8Start, count: name.utf8CodeUnitCount).elementsEqual(b[p..<end]) else { return nil }
            steps += end - p
            p = end
        }
        return at(p) == .slash ? skip(.slash, from: p) : nil
    }

    /// The end of the quotes that open right before `i`, on its line. Where that line has none left, no later path on it looks again.
    private mutating func quotesEnd(_ i: Int) -> Int? {
        let quote = at(i - 1)
        guard quote.isQuote || quote == .backtick, i >= unclosedPathQuoteUntil[quote] ?? 0 else { return nil }
        var j = i, looked = i
        defer { steps += looked - i }
        while j < b.count, !b[j].isLineEnd {
            if b[j] == quote {
                // the shell's ' in single quotes: '\'' or '"'"'
                if quote == .apostrophe, b[j...].starts(with: [39, 92, 39, 39]) { j += 4; continue }
                if quote == .apostrophe, b[j...].starts(with: [39, 34, 39, 34, 39]) { j += 5; continue }
                if quote != .apostrophe || !isWord(at: j + 1) {
                    looked = j + 1
                    while j > i, b[j - 1] == .backslash { j -= 1; looked += 1 }
                    return j
                }
            }
            j += 1
        }
        looked = j
        unclosedPathQuoteUntil[quote] = j
        return nil
    }

    /// The end of one name of a path: at a slash, or where the path ends.
    mutating func nameEnd(_ i: Int, quoted: Int?) -> Int {
        guard let quoted else { return pathEnd(i, atSlash: true) }
        var j = i
        while j < quoted, b[j] != .slash { j += 1 }
        steps += j - i
        return max(i, j)
    }

    /// The end of a word of a path, with the slashes in it.
    private mutating func wordEnd(_ i: Int) -> Int { pathEnd(i, atSlash: false) }

    private mutating func pathEnd(_ i: Int, atSlash: Bool) -> Int {
        var j = i, open = 0
        defer { steps += j - i }
        while j < b.count, !b[j].isBlank {
            if let e = placeholderEnd(j) { j = e; continue }
            switch b[j] {
            case .slash: if atSlash { return j }
            case .quote, .backtick, .less, .greater: return j
            // in a word it is one of its letters
            case .apostrophe: if !(isWord(before: j) && isWord(at: j + 1)) { return j }
            case UInt8(ascii: "("), .bracket, .brace: open += 1
            case UInt8(ascii: ")"), .bracketEnd, .braceEnd:
                if open == 0 { return j }
                open -= 1
            case .colon where at(j + 1).isDigit:
                // a line's number
                var d = j + 1
                while at(d).isDigit { d += 1 }
                if !isWord(at: d) { return j }
            case .comma, .colon, UInt8(ascii: ";"): if ends(j + 1, or: Self.openers) || startsAssignment(j + 1) { return j }
            case .ampersand: if startsAssignment(j + 1) { return j }
            case .dot:
                let after = skip(.dot, from: j)
                if after == b.count || b[after].isLineEnd || Self.closers.contains(b[after]) || (atSlash && b[after].isBlank) { return j }
                j = after - 1
            case .backslash:
                if at(j + 1) == .space { j += 1 } else if at(j + 1).isQuote || ByteSet("nrt").contains(at(j + 1)) { return j }
            default: break
            }
            j += 1
        }
        return j
    }

    // MARK: where a sentence goes on

    /// One of the words that stand between names in a sentence, in small letters.
    func isProse(_ r: Range<Int>) -> Bool {
        r.count < 10 && b[r.lowerBound].isLower && PathWords.prose.contains { $0.utf8.count == r.count && b[r].elementsEqual($0.utf8) }
    }

    /// Whether the word is the sentence's around a path, and no part of a name in it.
    private mutating func isSentence(_ s: Int, _ end: Int) -> Bool {
        var e = end
        while e > s, b[e - 1] == .dot { e -= 1 }
        steps += e - s
        let c = b[s]
        // (E2 and C2 begin dashes, arrows and dots, no letters)
        guard c.isAlnum || (c >= 0x80 && c != 0xE2 && c != 0xC2) || Self.wordStarts.contains(c) || ((c == .dash || c == .ampersand) && at(s + 1).isBlank) else { return true }
        if isProse(s..<e) { return true }
        // ("name=value"; a ":" that only ends the word is no value's)
        if let sign = b[s..<e].firstIndex(where: { !$0.isToken && $0 != .dot }), sign > s, b[sign] == .equals || b[sign] == .colon { return true }
        if e - s > 1, PathWords.errors.contains(where: { begins(s, $0) }) { return true }
        guard let slash = b[s..<e].firstIndex(of: .slash) else { return false }
        return isAny(s..<e, of: PathWords.pairs) || (b[s..<slash].allSatisfy(\.isDigit) && slash + 1 < e && b[(slash + 1)..<e].allSatisfy(\.isDigit))
    }
}
