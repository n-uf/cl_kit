// AppLifecycle · the redactor's second step: what gives itself away by its own form or is one of the names, wherever it stands
// outside what the first step found.

import Foundation

extension RedactorScan {
    private static let digests = ["sha256", "sha-256", "sha1", "commit", "rev", "digest", "checksum", "pin", "hash"]
    /// What stands before the ":" of an address that is no user with a password.
    private static let labels = ["mailto", "mail", "email", "e-mail", "address", "account", "user", "username", "login", "name", "owner", "author", "contact", "to", "from",
                                 "cc", "bcc", "by", "for"]
    private static let versions = ["version", "build"]
    private static let notMail = ByteSet("<>\"(),;:[]{}`"), hostEnds = ByteSet("/?#&|"), fieldEnds = ByteSet("=,;&?/|")

    mutating func scanEntities() {
        let found = RedactSpan.union(spans)
        // (`edge`: where the last thing found ended, and a new word begins whatever stands there; `floor`: where the last URL's host or
        // address did, which no later address reaches back over. It does over a key: the user before one is as much a part of it.)
        var i = 0, next = 0, host = 0, floor = 0, edge = 0
        partialTokenUntil = 0
        while i < b.count {
            if next < found.count, found[next].start <= i {
                i = max(i, found[next].end); edge = i; next += 1
                continue
            }
            while host < authorities.count, authorities[host].lowerBound <= i { floor = max(floor, authorities[host].upperBound); host += 1 }
            steps += 1
            let c = b[i], limit = next < found.count ? found[next].start : b.count, isFirst = i == edge
            if let e = placeholderEnd(i) { i = e; continue }
            if c == .at {
                i = i < floor ? i + 1 : address(i, from: floor)
                edge = i; floor = max(floor, i)
                continue
            }
            if c.isRun, isFirst || !b[i - 1].isRun { longRun(i, limit, before: next < found.count ? found[next] : nil) }
            if c.isAlnum, isFirst || !b[i - 1].isAlnum {
                if isUUID(i) { add(i, i + 36, .id) }
                if c.isDigit { ip(i) }
                if i >= partialTokenUntil, isFirst || b[i - 1] != .underscore, let (e, _) = signedToken(i) { add(i, e, .truncatedKey); partialTokenUntil = e; steps += e - i }
            }
            if identity.nameStarts.contains(c), !isWord(before: i) {
                for name in identity.names {
                    if let e = end(of: name, at: i), !isWord(at: e) { add(i, e, .name); break }
                }
            }
            i += 1
        }
    }

    // MARK: long ids

    /// Where the run of base64 at `i` ends: at what was found next, unless that is a key which begins after a "/" or a "+" of the run
    /// and has nothing else in it ("sk-" may as well stand in the middle of base64). Such a run is read on once.
    private mutating func runEnd(_ i: Int, _ limit: Int, before found: RedactSpan?) -> Int {
        guard i >= runUntil, let found, found.kind == .key, limit > i, at(limit - 1) == .slash || at(limit - 1) == .plus, b[i..<limit].allSatisfy(\.isRun) else { return limit }
        var e = limit
        while e < b.count, b[e].isRun { e += 1 }
        steps += e - i
        runUntil = e
        return e < found.end ? limit : e
    }

    /// 24 or more of base64's characters in a row that aren't words: a key or an id of a form not known here.
    private mutating func longRun(_ i: Int, _ limit: Int, before found: RedactSpan?) {
        let limit = runEnd(i, limit, before: found)
        var e = i, hasSmall = false, hasCapital = false, hasDigit = false, isBeside = false
        while e < limit, b[e].isRun {
            let c = b[e], before = e > i ? b[e - 1] : 0
            hasSmall = hasSmall || c.isLower; hasCapital = hasCapital || c.isUpper; hasDigit = hasDigit || c.isDigit
            isBeside = isBeside || (c.isDigit && (before.isLetter || before == .plus)) || (before.isDigit && (c.isLetter || c == .plus))
            e += 1
        }
        steps += e - i
        var s = i
        while s < e, !b[s].isAlnum, b[s] != .underscore { s += 1 }
        guard e - s >= 24, hasDigit, hasSmall || hasCapital else { return }
        steps += e - s
        // "name=…": the name stays, unless it is one itself
        var v = s
        if let equals = b[s..<e].firstIndex(of: .equals), equals + 1 < e, b[equals + 1] != .equals, !(equals - s >= 24 && isMixed(b[s..<equals])) {
            v = equals + 1
            while v < e, !b[v].isAlnum, b[v] != .underscore { v += 1 }
        }
        if isDigest(v..<e) { return }
        // small and capital letters, and a digit right beside a letter, which a plain path (node/24, word/1) doesn't have: whole, its
        // slashes too
        if hasSmall, hasCapital, isBeside { return add(v, e, .id) }
        for part in b[s..<e].split(separator: .slash) where part.count >= 24 && isMixed(part) && !isDigest(part.indices) {
            add(part.indices.contains(v) ? v : part.startIndex, part.endIndex, .id)
        }
    }

    private func isMixed(_ part: ArraySlice<UInt8>) -> Bool { part.contains(where: \.isDigit) && part.contains(where: \.isLetter) }

    /// A commit or a SHA-256 in full, right after a word that says so ("commit …", "sha256: …"), and that word no secret's.
    private mutating func isDigest(_ r: Range<Int>) -> Bool {
        guard r.count == 40 || r.count == 64, b[r].allSatisfy({ $0.isDigit || ($0.isHex && $0.isLower) }) else { return false }
        var j = r.lowerBound
        func back(_ isSkipped: (UInt8) -> Bool) { while j > 0, isSkipped(b[j - 1]) { j -= 1 } }
        back { $0.isQuote || $0 == .backslash }
        back { $0 == .space }
        if at(j - 1) == .colon || at(j - 1) == .equals {
            j -= 1
            back { $0 == .space }
            back { $0.isQuote || $0 == .backslash }
        } else if at(j) != .space { return false }
        let e = j
        back { $0.isToken }
        steps += r.lowerBound - j
        let name = j..<e
        guard !isSecret(name, isFlag: true) else { return false }
        return Self.digests.contains { word in
            let s = e - word.utf8.count
            return s >= j && begins(s, word) && (s == j || !b[s - 1].isAlnum || (b[s].isUpper && b[s - 1].isLower))
        }
    }

    private func isUUID(_ i: Int) -> Bool {
        guard i + 36 <= b.count, b[i + 8] == .dash, !at(i + 36).isAlnum else { return false }
        return (0..<36).allSatisfy { [8, 13, 18, 23].contains($0) ? b[i + $0] == .dash : b[i + $0].isHex }
    }

    // MARK: addresses

    /// Four numbers up to 255 with dots between; not a version, and not a part of a longer row.
    private mutating func ip(_ i: Int) {
        guard !(at(i - 1) == .dot && at(i - 2).isDigit) else { return }
        var e = i
        for part in 0..<4 {
            if part > 0 { guard at(e) == .dot else { return }; e += 1 }
            var v = 0, n = 0
            while n < 4, at(e).isDigit { v = v * 10 + Int(b[e] - 48); e += 1; n += 1 }
            steps += n
            guard 1...3 ~= n, v <= 255 else { return }
        }
        guard !at(e).isAlnum, !(at(e) == .dot && at(e + 1).isDigit) else { return }
        var w = i
        while w > 0, i - w < 4, ByteSet(" :=\"'").contains(b[w - 1]) { w -= 1 }
        if w < i, Self.versions.contains(where: { begins(w - $0.utf8.count, $0) }) { return }
        add(i, e, .ip)
    }

    /// At "@": an address in any script, or a user and a password before a host, which stays. Nothing before `floor` is part of it.
    private mutating func address(_ i: Int, from floor: Int) -> Int {
        func isMail(_ j: Int) -> Bool {
            b[j] == .apostrophe ? isWord(before: j) && isWord(at: j + 1) : !b[j].isBlank && !Self.notMail.contains(b[j])
        }
        var s = i, e = i + 1
        while s > floor, isMail(s - 1) { s -= 1 }
        steps += i - s
        // (a host that was read already ends where it did)
        if e < hostUntil {
            e = hostUntil
        } else {
            while e < b.count, isMail(e), !Self.hostEnds.contains(b[e]) { e += 1 }
            steps += e - i
            hostUntil = e
        }
        // (the "\" is JSON's, before the "/" that ends the host)
        while e > i + 1, b[e - 1] == .dot || (b[e - 1] == .backslash && at(e) == .slash) { e -= 1 }
        guard e > i + 1 else { return i + 1 }

        // user:password@host, to the last "@" of the word
        var t = s, isURL = false
        while t > floor, !b[t - 1].isBlank, !b[t - 1].isQuote, !ByteSet("<>()[]{}`").contains(b[t - 1]) { t -= 1 }
        steps += i - t
        for colon in t..<i where b[colon] == .colon && colon + 1 < i {
            // ("https:\/\/…", as JSON may write it: a scheme, no user, and what follows it is no label)
            if startsEscapedHost(colon + 1) { isURL = true; continue }
            var u = colon
            while u > t, !Self.fieldEnds.contains(b[u - 1]), b[u - 1] != .colon { u -= 1 }
            guard u < colon, isURL || !Self.labels.contains(where: { equals(u..<colon, $0) }) else { continue }
            var last = i, j = i + 1
            while j < b.count, !b[j].isBlank, !b[j].isQuote, b[j] != .less, b[j] != .greater { if b[j] == .at { last = j }; j += 1 }
            steps += j - i
            add(u, last, .credentials)
            return last + 1
        }

        // "email=…" and "/users/…" before it stay
        if let equals = b[s..<i].lastIndex(of: .equals), b[s..<equals].allSatisfy({ $0.isToken || Self.fieldEnds.contains($0) }) { s = equals + 1 }
        if at(s) == .slash || (at(s) == .backslash && at(s + 1) == .slash), let slash = b[s..<i].lastIndex(of: .slash) { s = slash + 1 }
        guard s < i else { return skip(.at, from: i) }
        // (nothing between a slash and the "@": a package's scope; and no host is a home folder, or what an earlier redaction left of one)
        guard b[i - 1] != .slash, b[i + 1] != .tilde else { return i + 1 }
        add(s, e, .address)
        return e
    }

    /// The "\/\/" of a URL whose slashes are escaped, once or more often.
    private func startsEscapedHost(_ i: Int) -> Bool {
        var j = i
        for _ in 0..<2 {
            let from = j
            while at(j) == .backslash, j - from < 8 { j += 1 }
            guard j > from, at(j) == .slash else { return false }
            j += 1
        }
        return true
    }
}
