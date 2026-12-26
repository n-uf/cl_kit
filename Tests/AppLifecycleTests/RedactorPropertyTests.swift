import Foundation
import Testing
@testable import AppLifecycle

/// The same numbers on every run: a red case can be run again.
private struct Seeded: RandomNumberGenerator {
    var state: UInt64
    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }

    /// A word nothing but its place gives away: letters only, no sentence's, and not twice.
    mutating func canary() -> String { "Zq" + String((0..<7).map { _ in "bcdfghjklmnpqrstvwxz".randomElement(using: &self)! }) }
}

/// What holds for every text, tried on generated ones: each secret form in each quoting in each container, each folder form in each
/// place, and what they leave alone.
@Suite(.serialized, .timeLimit(.minutes(2))) struct RedactorPropertyTests {
    static let redactor = Redactor(home: "/Users/kim.sample", user: "kim.sample", names: ["Acme Payroll"])
    static let email = "zed.sample@example.com"
    /// (apart from the names put after it, which a scan of the sources for people's folders would stop at)
    static let users = "/Users/"
    /// Never taken out, whatever stands on the lines around them.
    static let sentinels = ["~/.claude/settings.json and hooks 3/4 ok", "version 1.2.3.4", "build 1.2.3.4", "v1.2.3.4", "node/24", "word/1", "Input/output error", "~/Documents",
                            "NSApplicationDidFinishLaunchingNotification", "Claude Code 2.1.326 is too old", "http/1.1 and http/2", "~/.zshrc:12: read/write"]

    /// The text as a reader would see through it: its escapes off, its accents one way, no case.
    static func plain(_ s: String) -> String { (s.removingPercentEncoding ?? s).precomposedStringWithCanonicalMapping.lowercased() }

    /// Nothing of `canaries` is left of the text, all of `kept` is, and a second pass changes nothing.
    func check(_ text: String, hides canaries: [String], keeps kept: [String] = [], with r: Redactor = redactor, as what: String = "", _ line: SourceLocation = #_sourceLocation) {
        let out = r.redact(text), seen = Self.plain(out), again = r.redact(out)
        func record(_ s: String) { Issue.record("\(what): \(s) \(text.debugDescription): \(out.debugDescription)", sourceLocation: line) }
        for c in canaries where seen.contains(Self.plain(c)) { record("\(c) left of") }
        for k in kept where !out.contains(k) { record("\(k) gone from") }
        if again != out { record("\(again.debugDescription) the second time, of") }
    }

    // MARK: 1 · nothing is left of a secret or a folder

    @Test func nothingIsLeftOfASecretInAnyQuotingAndContainer() {
        var g = Seeded(state: 1)
        // (what is written, and whether it goes to the end of its line: nothing can follow it there)
        let quotings: [(String, (String, String, String) -> String, Bool)] = [
            ("raw", { "\($0)\($1)\($2)" }, false),
            ("raw, an apostrophe in it", { "\($0)'\($1)\($2)" }, false),
            ("single", { "'\($0) \($1) \($2)'" }, false),
            ("single, spliced with a backslash", { #"'\#($0)'\''\#($1) \#($2)'"# }, false),
            ("single, spliced with double quotes", { #"'\#($0)'"'"'\#($1) \#($2)'"# }, false),
            ("the shell's $'", { #"$'\#($0)\' \#($1) \#($2)'"# }, false),
            ("double", { "\"\($0) \($1) \($2)\"" }, false),
            ("double, an escaped quote in it", { #""\#($0)\"\#($1) \#($2)""# }, false),
            ("double, a backslash at its end", { #""\#($0) \#($1) \#($2)\\""# }, false),
            ("escaped", { #"\"\#($0) \#($1) \#($2)\""# }, false),
            ("escaped, an escaped quote in it", { #"\"\#($0) \\\"\#($1) \#($2)\""# }, false),
            ("not closed", { "\"\($0) \($1) \($2)" }, true),
            ("single, not closed", { "'\($0) \($1) \($2)" }, true),
        ]
        let containers: [(String, (String) -> String)] = [
            ("a flag", { "tool --api-key \($0)" }), ("a flag with =", { "tool --db-passphrase=\($0)" }), ("a flag and a line's end", { "tool --password\n\($0)" }),
            ("other flags", { "tool --secret_access_key \($0)" }), ("a flag by a word of it", { "tool --auth \($0)" }), ("a list of arguments", { "[\"tool\", \"--password\", \($0)" }),
            ("the environment", { "export DB_PASSWORD=\($0)" }), ("JSON", { "{\"clientSecret\": \($0)" }), ("a dictionary", { "{'passphrase': \($0)" }),
            ("YAML", { "x-api-key: \($0)" }), ("an array", { "{\"tokens_secret\": [\n  \($0)" }), ("a sign-in header", { "Authorization: Bearer \($0)" }),
        ]
        for (quoting, write, toLineEnd) in quotings {
            for (container, hold) in containers {
                for end in toLineEnd ? ["\n", ""] : ["\n", "", " and then", ", then", "; then"] {
                    // (the shell's ways of joining are no list's or YAML's, but nothing may be left there either)
                    let parts = [g.canary(), g.canary(), g.canary()]
                    let after = end == "\n" ? "\nnode/24 and word/1" : end
                    check("Claude Code 2.1.326\n" + hold(write(parts[0], parts[1], parts[2])) + after, hides: parts,
                          keeps: ["Claude Code 2.1.326\n"] + (end == "\n" ? ["\nnode/24 and word/1"] : []), as: "\(quoting), in \(container)")
                }
            }
        }
    }

    @Test func nothingIsLeftOfCookiesUrlsAndBlocks() {
        var g = Seeded(state: 2)
        for _ in 0..<60 {
            let a = g.canary(), b = g.canary()
            for t in ["Set-Cookie: sid=\(a); Path=/; x=\(b)\nnode/24", "{\"Set-Cookie\": [\"sid=\(a); Path=/\", \"x=\(b)\"]}\nnode/24", "{\"Cookie\": [\n  \"sid=\(a)\",\n  \"x=\(b)\"\n]}\nnode/24",
                      "{'Set-Cookie': 'sid=\(a) \(b)'}\nnode/24", "{'Set-Cookie': ['sid=\(a)', 'x=\(b)']}\nnode/24", "curl -H 'Cookie: sid=\(a); x=\(b)' node/24",
                      "https://\(a):\(b)@example.test/x node/24", "https://\(a):p@\(b)@example.test/x node/24", "https://\(a):p,\(b)@example.test/x node/24", "https://\(a):p/\(b)@example.test/x node/24",
                      "https://\(a)\(b)@example.test/x node/24", "see \(a):p@\(b)@example.test node/24", "https://example.test/x?api_token=\(a)\(b)&y=1 node/24",
                      "-----BEGIN PRIVATE " + "KEY-----\n\(a)\n\(b)\n-----END PRIVATE " + "KEY-----\nnode/24", "x \(a)%40example.com \(b)%40example.com node/24",
                      "{\"log\": \"{\\\"password\\\": \\\"\(a) \(b)\\\"}\"} node/24", "{\"credentials\": {\"a\": \"\(a)}\", \"b\": [\"\(b)\"]}} node/24"] {
                check(t, hides: [a, b], keeps: ["node/24"])
            }
            check("-----BEGIN PRIVATE " + "KEY-----\n\(a)\n\(b)", hides: [a, b])
        }
        let r = Self.redactor
        #expect(r.redact("https://user:p@ss@db.example.test/x") == "https://<credentials>@db.example.test/x")
        #expect(r.redact("postgres://admin:hunter2@10.0.1.5:5432/prod") == "postgres://<credentials>@<ip>:5432/prod")
        #expect(r.redact("mailto:zed.sample@example.com") == "mailto:<address>")
    }

    @Test func nothingIsLeftOfAFolderHoweverItIsWritten() async {
        var g = Seeded(state: 3)
        let home = "\(Self.users)José Sample", r = Redactor(home: home, user: "jsample")
        let roots = ["/Users/kim.sample/", "\(Self.users)Kim Sample/", "/home/kim/", "/System/Volumes/Data\(Self.users)kim/", "/Volumes/", "/opt/projects/", "~/", "~/Documents/", "~/.claude/projects/", "~/.config/",
                     home.precomposedStringWithCanonicalMapping + "/", home.decomposedStringWithCanonicalMapping.uppercased() + "/Library/", "/System/Volumes/Data" + home + "/"]
        for root in roots {
            await Task.yield()
            for _ in 0..<12 {
                let a = g.canary(), b = g.canary(), c = g.canary(), low = g.canary().lowercased()
                for tail in ["\(a)/\(b)/\(c).csv", "\(a)//\(b)///\(c).csv", "\(a).com \(b)/2026/\(c).pdf", "\(a)'s \(b)/x/\(c).txt", "\(a) \(b) 2026/\(c)", "\(a)/\(b) \(c) 2026.pdf", "\(a) (\(b))/\(c)"] {
                    for path in [root + tail, (root + tail).replacingOccurrences(of: "/", with: "//")] {
                        for (before, after) in [("opened ", " is full"), ("opened ", ": Permission denied"), ("opened ", " Permission denied"), ("at ", ", node/24"), ("(", ") ok"), ("\"", "\" ok"), ("'", "' ok"), ("f=", "\nnode/24")] {
                            check(before + path + after, hides: [a, b, c], keeps: [before, after], with: r)
                        }
                    }
                    let path = root + tail
                    check("{\"f\": \"" + path.replacingOccurrences(of: "/", with: "\\/") + "\"} ok", hides: [a, b, c], keeps: ["\"} ok"], with: r)
                    check("{\"f\": \"" + path.replacingOccurrences(of: "/", with: "\\u002f") + "\"} ok", hides: [a, b, c], keeps: ["\"} ok"], with: r)
                    check("GET /x?f=" + path.addingPercentEncoding(withAllowedCharacters: .alphanumerics)!, hides: [a, b, c], with: r)
                }
                // small letters too, once inside the folder; and a name alone below home
                check("disk /Volumes/\(low) \(b.lowercased()) is full", hides: [low, b], keeps: ["disk /Volumes/<path> is full"], with: r)
                for t in ["~/\(a)", "~/\(a) \(b)", "~/.\(low)", "~/.claude-\(low)", "~/\(a)/"] { check(t + " is there", hides: [a, b, low], keeps: ["~/<path> is there"], with: r) }
            }
        }
        #expect(r.redact("in \(home.decomposedStringWithCanonicalMapping)/Documents, \(Self.users)Josée") == "in ~/Documents, ~")
        #expect(Redactor(home: "/srv/al", user: "").redact("/srv/al/Documents /srv/alice") == "~/Documents /srv/alice", "a longer name is another folder")
        #expect(Redactor(home: "/System/Volumes/Data/srv/al", user: "").redact("/srv/al/Documents") == "~/Documents")
    }

    // MARK: 2 · what helps stays

    @Test func whatHelpsStaysWhateverIsAroundIt() {
        var g = Seeded(state: 4)
        for _ in 0..<400 {
            let a = g.canary(), b = g.canary()
            let payloads = ["--api-key=\"\(a) \(b)\"", "password='\(a)'\\''\(b)'", "token: \(a)\(b)", "/Volumes/\(a) \(b)/x.csv", "\"/opt/projects/\(a) \(b)\"", "{\"secret\": \"\(a)\"}",
                            "https://\(a):\(b)@example.test", "\(a).\(b)@example.com", "Cookie: \(a)=\(b)", "\"password\": \"\(a) \(b)"]
            var lines: [String] = []
            for _ in 0..<Int.random(in: 2...6, using: &g) { lines += [payloads.randomElement(using: &g)!, Self.sentinels.randomElement(using: &g)!] }
            check(lines.joined(separator: "\n"), hides: [a, b], keeps: lines.enumerated().filter { $0.offset % 2 == 1 }.map(\.element))
        }
        for s in Self.sentinels { #expect(Self.redactor.redact(s) == s) }
        for (t, want) in [("opened /Users/someone.else Permission denied", "opened ~ Permission denied"), ("opened \(Self.users)Alice Permission denied", "opened ~ Permission denied"),
                          ("opened \(Self.users)Alice Today", "opened ~ Today"), ("opened \(Self.users)Alice Input/output error", "opened ~ Input/output error"), ("disk /Volumes/Sample Backup is full", "disk /Volumes/<path> is full"),
                          ("~/.claude/projects//sample/x.jsonl", "~/.claude/<path>"), ("cwd=\"~/Sample Client/My File.txt\"", "cwd=\"~/<path>\""), ("PWD=/Users/kim.sample/Documents", "PWD=~/Documents"),
                          ("export PASSPHRASE='two words' ok", "export PASSPHRASE='<key>' ok"), (#"{\"passphrase\": \"two words\"}"#, #"{\"passphrase\": \"<key>\"}"#),
                          ("password=hunter'2secret rest", "password=<key> rest"), ("tool --password hun,ter2 --ok", "tool --password <key> --ok"), ("tool --password --verbose x", "tool --password --verbose x"),
                          ("~/Sample -> /Volumes/Sample & Sons/[2] x | wc", "~/<path> -> /Volumes/<path> | wc"), ("cd /opt/projects/sample && make", "cd /opt/projects/<path> && make"),
                          ("in /opt/projects/sample tries=3 token=two", "in /opt/projects/<path> tries=3 token=<key>"), ("auth: ok, max_tokens: 4096", "auth: ok, max_tokens: 4096"), ("db_pass=two auth_pat=three", "db_pass=<key> auth_pat=<key>"),
                          ("{\"api_key\":\"cut off", "{\"api_key\":\"<key>"), ("oid 1.2.3.4.5, peer 203.0.113.7.", "oid 1.2.3.4.5, peer <ip>.")] {
            #expect(Self.redactor.redact(t) == want)
        }
    }

    /// A digest in full stays after a word that says it is one; the same digits alone, or a secret's, go.
    @Test func aDigestStaysOnlyWhenItIsNamed() {
        var g = Seeded(state: 5)
        for length in [40, 64] {
            for _ in 0..<50 {
                let hex = "a1" + String((2..<length).map { _ in "0123456789abcdef".randomElement(using: &g)! })
                for label in ["sha256:", "sha-256 ", "SHA256=", "sha1: ", "commit ", "rev=", "digest: ", "checksum ", "pin=", "hash: ", "\"commit\": \"", "launcher_sha256="] {
                    #expect(Self.redactor.redact("see \(label)\(hex)") == "see \(label)\(hex)")
                }
                #expect(Self.redactor.redact("see \(hex) there") == "see <id> there")
                #expect(Self.redactor.redact("commit \(hex.dropLast())") == "commit <id>" && Self.redactor.redact("commit \(hex.uppercased())") == "commit <id>")
                #expect(Self.redactor.redact("secret_hash_key=\(hex)") == "secret_hash_key=<key>" && Self.redactor.redact("secret_hash=\(hex)") == "secret_hash=<key>")
                #expect(Self.redactor.redact("--token-hash \(hex)") == "--token-hash <key>" && Self.redactor.redact("token_sha256 \(hex)") == "token_sha256 <id>")
            }
        }
    }

    // MARK: 3 · overlaps

    @Test func whatOverlapsGoesWhole() {
        var g = Seeded(state: 6)
        let r = Self.redactor, inner = [Self.email, "/Users/kim.sample/x", "10.0.0.9", "kim.sample", "Acme Payroll", "00000000-0000-4000-8000-0000000000AB", "AKIA" + "0123456789ABCDEF", "ghp_" + "abcdef123456",
                                        "eyJhbGci" + ".eyJz.dWIi", "token=x", "https://example.test/x", "/Volumes/A B/c", "Bearer abcdefgh"]
        for _ in 0..<300 {
            let value = (0..<4).map { _ in inner.randomElement(using: &g)! }.joined(separator: ["-", " ", ", ", "/"].randomElement(using: &g)!)
            #expect(r.redact("tool --api-key=\"pre-\(value)-post\" ok") == "tool --api-key=\"<key>\" ok", "\(value)")
            #expect(r.redact("{\"password\": \"\(value)\", \"n\": 1}") == "{\"password\": \"<key>\", \"n\": 1}", "\(value)")
        }
        #expect(Redactor(home: "\(Self.users)admin", user: "admin").redact("dsn=admin:Sup3r!@10.0.0.9/db") == "dsn=<credentials>@<ip>/db")

        // the rule itself, against marking each byte
        for _ in 0..<500 {
            let spans = (0..<Int.random(in: 0...8, using: &g)).map { _ in
                let s = Int.random(in: 0..<40, using: &g)
                return RedactSpan(s, s + Int.random(in: 1...10, using: &g), RedactionKind.allCases.randomElement(using: &g)!)
            }
            let out = RedactSpan.union(spans)
            #expect(Set(spans.flatMap { $0.start..<$0.end }) == Set(out.flatMap { $0.start..<$0.end }) && zip(out, out.dropFirst()).allSatisfy { $0.end <= $1.start })
            #expect(out.allSatisfy { o in o.kind.rawValue == spans.filter { $0.start >= o.start && $0.end <= o.end }.map(\.kind.rawValue).max() })
        }
    }

    // MARK: 4 · twice is once

    @Test func aSecondPassChangesNothing() async {
        var g = Seeded(state: 7)
        let hostile = Redactor(home: "\(Self.users)key", user: "key", names: ["path", "name", "ip"])
        let words = Self.sentinels + ["key", "path", "name", "ip", "<key>", "<key>LEFT", "<path>", "--secret=<key>LEFT", "token: <name>LEFT", "~/<path>LEFT", "/Volumes/<path>LEFT/x", "password=\"<key>LEFT\"",
                                      "key = \"key\"", "\(Self.users)key/key/path", "path=\(Self.users)key", Self.email, "10.0.0.1", "Bearer abcdefgh", "Basic key", "Cookie: name=key", "\"password\": \"a b",
                                      "{\"m\": \"\\\"token\\\": \\\"a b\\\"\"}", "?f=%2FUsers%2Fkey%2Fab%20c", "admin:pw!@10.0.0.9/db", "a1b2c3d4e5f6a7b8c9d0e1f2a3b4", "Acme Payroll", "eyJ" + "abcdef", "and", "is"]
        for i in 0..<4_000 {
            if i & 0xFF == 0 { await Task.yield() }
            let text = (0..<Int.random(in: 1...6, using: &g)).map { _ in words.randomElement(using: &g)! }.joined(separator: [" ", "\n", ", ", "; "].randomElement(using: &g)!)
            for r in [Self.redactor, hostile] {
                let once = r.redact(text), twice = r.redact(once)
                #expect(once == twice, "\(text.debugDescription)")
            }
        }
        for t in ["--secret=<key>LEFT", "token: <name>LEFT", "~/<path>LEFT", "/Volumes/<path>LEFT/x", "password=\"<key>LEFT\"", "https://<credentials>LEFT@example.test"] {
            #expect(!hostile.redact(t).contains("LEFT"), "\(hostile.redact(t))")
        }
        #expect(hostile.redact("<key> <path> <ip> <name>") == "<key> <path> <ip> <name>")
    }

    // MARK: 5 · linear

    /// The bytes looked at are no more than 8 for each byte of the text, at every size, on texts made to be read over and over.
    @Test func theWorkGrowsWithTheTextAndNoFaster() async {
        for size in [4_000, 40_000, 400_000] {
            // (the largest size only for some: without the optimiser each takes most of a second)
            for unit in size == 400_000 ? ["-", "a", "Set-Cookie: [", "token='", "a@"] : ["-", "a", "Set-Cookie: [", "token=", "token='", "token=\"token='", "token=\\\"", "token={\n", "token=\"\n", "token=[", "--token ", "a@", "a:b@", "x://a:b/", "sk-", "eyJ-", "eyJa.", "/", "/Users/", "~/a ",
                         "~/.claude/a b ", "'~/x", "/Volumes/A ", "\\", "\\/a", "%41", "bearer ", " ", "=", "1.", "<", "\"", "-----BEGIN A", "kim.sampl "] {
                await Task.yield()
                let text = String(repeating: unit, count: size / unit.utf8.count), steps = Self.redactor.redactWithStepCount(text).steps
                #expect(steps <= 8 * text.utf8.count, "\(unit.debugDescription) × \(size): \(Double(steps) / Double(text.utf8.count)) for each byte")
            }
            for unit in ["zqcanary ", "zqcanary\\\" ", "zqcanary' "] {
                let value = String(repeating: unit, count: size / unit.utf8.count)
                for (text, want) in [("password=\"\(value)\" ok", "password=\"<key>\" ok"), ("password=\"\(value)", "password=\"<key>"), ("{\"token\": \"\(value)\", \"n\": 1}", "{\"token\": \"<key>\", \"n\": 1}")] {
                    await Task.yield()
                    let start = ContinuousClock.now, (out, steps) = Self.redactor.redactWithStepCount(text), took = ContinuousClock.now - start
                    #expect(out == want && steps <= 8 * text.utf8.count, "\(unit) × \(size): \(steps) steps, \(out.prefix(80))")
                    // (the steps are the measure; the clock only says that a step is a small one, and less so without the optimiser)
                    #if DEBUG
                    #expect(took < .seconds(5))
                    #else
                    #expect(took < .milliseconds(50))
                    #endif
                }
            }
        }
        let dashes = String(repeating: "-", count: 2_000)
        #expect(Self.redactor.redact(dashes) == dashes)
    }

    /// The same for what is looked back or ahead for: dashes in a name, a path's quote that never closes, escapes, headers, "@" alone;
    /// and for rows of random pieces, whatever they come to.
    @Test func theWorkOfLookingAheadGrowsWithTheTextToo() async {
        var g = Seeded(state: 9)
        let pieces = ["-", "--", "--a", "--key", "a", "key", "token", "=", ":", ": ", " ", "\n", "\"", "'", "`", "\\", "\\\"", "\\/", "/", "//", "~/", "/Users/", "/Volumes/a", "/opt/projects/", "@", ".", ",", "{", "}", "[", "]", "<", "<key>", "(", "%2F",
                      "Bearer ", "Authorization:", "Cookie:", "://", "sk-" + "abcdefg", "eyJ" + "a", "a1B2", "+", "“", "é", "7", "kim.sample", "-----BEGIN ", "-----END ", "$'", "&", ";", "#"]
        var units = ["--a", "a--a", "--a”", "--key-", "\"/Users/sample","'/Volumes/a b", "`~/a ", "\"//opt/projects/a", "\\\"/Users/sample","@", "/@", "a,@", "=@", "@~", "Authorization:$''", "Authorization:\\\"x]", "Authorization:", "Authorization: ", "Authorization:Basic ", "token=\"a\"\\\\", "password=\"a\n=", "a=\"\n",
                     "-----BEGIN ", "-----BEGIN A ", "a/sk-" + "abcdefg/", "a+sk-" + "abcdefg.", "sk-" + "abcdefg@", "x:sk-" + "abcdefg@", ":\\/", ":\\/\\/a@", "token={'", "token={\\\"}", "--key\" ", "%2F%2FUsers", "token= \n"]
        for _ in 0..<400 { units.append((0..<Int.random(in: 1...5, using: &g)).map { _ in pieces.randomElement(using: &g)! }.joined()) }
        for (i, unit) in units.enumerated() {
            if i & 0xF == 0 { await Task.yield() }
            for head in ["", "password=\"", "'/Users/"] {
                let text = head + String(repeating: unit, count: 3_000 / unit.utf8.count), steps = Self.redactor.redactWithStepCount(text).steps
                #expect(steps <= 24 * text.utf8.count, "\(head)\(unit.debugDescription): \(Double(steps) / Double(text.utf8.count)) for each byte")
            }
        }
        // (what is only skipped over is counted as well: the text itself, each of its blanks or backslashes, and the look for escapes)
        for (text, least) in [("-----BEGIN " + String(repeating: "A ", count: 500), 3), ("token= " + String(repeating: " ", count: 1_000), 3), (String(repeating: "\\", count: 1_000), 4), (String(repeating: "a ", count: 500), 3)] {
            #expect(Self.redactor.redactWithStepCount(text).steps >= least * text.utf8.count, "\(text.prefix(20).debugDescription)")
        }
    }

    // MARK: 6 · one case for each way something was once left over

    /// A quote that isn't closed hides its whole line: its words may be the passphrase's.
    @Test func anUnclosedSecretGoesToTheEndOfItsLine() {
        for (t, want) in [("PASSPHRASE=\"correct horse is full", "PASSPHRASE=\"<key>"), ("{\"api_key\":\"secret after", "{\"api_key\":\"<key>"), ("{\"passphrase\":\"my key will not be found here now", "{\"passphrase\":\"<key>"),
                          ("password='it is\nnode/24 is here", "password='<key>\nnode/24 is here"), ("password=\"is not\r\nnode/24", "password=\"<key>\r\nnode/24"), ("password=\"and", "password=\"<key>")] {
            #expect(Self.redactor.redact(t) == want)
        }
        var g = Seeded(state: 10)
        let hostile = Redactor(home: "\(Self.users)user", user: "user", names: ["after", "key"])
        for _ in 0..<300 {
            // (without "can't" and the like: an apostrophe closes a single quote)
            let words = (0..<Int.random(in: 1...5, using: &g)).map { _ in PathWords.prose.filter { !$0.contains("'") }.randomElement(using: &g)! }, a = g.canary()
            for open in ["DB_PASSWORD=\"", "{\"secret\": \"", "{'token': '", "--password '"] {
                check(open + a + " " + words.joined(separator: " ") + "\nnode/24", hides: [a], keeps: [open + "<key>\nnode/24"])
            }
            // ('user == "after"': a quote in the line that closes nothing)
            for t in ["password=\"\(a) if user == \"after\"", "if user == \"after\" then key=\"\(a) is", "key = \"\(a)\nuser == \"after\" is", "user == \"after\""] {
                for r in [Self.redactor, hostile] { check(t, hides: t.contains(a) ? [a] : [], with: r) }
            }
        }
    }

    /// The last line of a closed value may end in base64's padding; a name's "=" before a quote that opens looks the same.
    @Test func aSecretOverMoreLinesGoesWithItsPadding() {
        for (t, want) in [("password=\"QUJDRE" + "VGR0hJ\nSktMTU5P" + "UA==\" ok", "password=\"<key>\" ok"), ("password=\"QUJDRE" + "VGR0hJ\n  SktMTU5PUFE=\"\nnode/24", "password=\"<key>\"\nnode/24"),
                          ("{'secret': 'QUJDRE" + "VGR0hJ\r\nSktMTU5P" + "UA=='}", "{'secret': '<key>'}"), ("password=\"cut off\nif name=\"x\" is", "password=\"<key>\nif name=\"x\" is"),
                          ("password=\"cut off\nsee name=\" x\"", "password=\"<key>\nsee name=\" x\"")] {
            #expect(Self.redactor.redact(t) == want)
        }
        check("password=\"cut Zqoff\nkey=\" Zqhidden words\"", hides: ["Zqoff", "Zqhidden", "words"])
        check("password=\"cut Zqoff\nZqlast" + "key=\" ok", hides: ["Zqoff", "Zqlast"])
    }

    @Test func dashesInANameBeginNoFlag() {
        let r = Self.redactor
        #expect(r.redact("see a--key b and a_--token c") == "see a--key b and a_--token c")
        for before in ["", " ", "(", "\"", "'", ",", "=", "“", "（", "\n"] { check(before + "--password Zqhidden ok", hides: ["Zqhidden"], keeps: [before + "--password <key>"]) }
        // a key in a flag's name is found all the same
        check("tool --x-ghp_" + "Zqabcdefgh --a--password Zqhidden", hides: ["Zqabcdefgh", "Zqhidden"], keeps: ["tool --x-<key> --a--password <key>"])
    }

    /// The user before a key, in an address: the first step finds the key, the address is both.
    @Test func whatStandsBeforeAKeyInAnAddressGoesWithIt() {
        var g = Seeded(state: 11)
        let jwt = "eyJhbGci" + ".eyJzdWIi" + ".c2lnbmF0"
        for _ in 0..<60 {
            let a = g.canary(), b = g.canary()
            for t in ["\(a):ghp_" + "\(b)12@example.test", "\(a):" + jwt + "@example.com", "\(a).sk-" + "\(b)@example.com", "\(a):x-" + jwt + "-\(b)@example.test", "\(a):AKIA" + "0123456789ABCDEF" + "/\(b)@example.test", "\(a):x@~\(b)@example.test"] {
                for (before, after) in [("", ""), ("git clone ", " node/24"), ("\"", "\", node/24"), ("(", ") node/24"), ("https://\(a)\(b)@example.test/x ", "")] {
                    check(before + t + after, hides: [a, b, "eyJ", "AKIA", "ghp_"], keeps: after.isEmpty ? [] : [after])
                }
            }
        }
        #expect(Self.redactor.redact("admin:ghp_" + "abcdef123456@example.test") == "<key>@example.test")
        // what an address before it ended with isn't taken again, nor a URL's host
        #expect(Self.redactor.redact("https://example.test/a@example.com") == "https://example.test/<address>")
    }

    @Test func aBraceInQuotesEndsNoObject() {
        for t in ["{'credentials': {'a': 'x}y', 'b': 'mysecret'}} node/24", "{\"credentials\": {\"a\": \"x}y\", \"b\": \"mysecret\"}} node/24", "{'credentials': {'a': 'it\\'s x}y', 'b': 'mysecret'}} node/24",
                  "{'credentials': {'a': \"it's x}y\", 'b': 'mysecret'}} node/24", "{\"credentials\": {\"a\": \"'x}y\", \"b\": \"mysecret\"}} node/24", #"{\"credentials\": {\"a\": \"x}y\", \"b\": \"mysecret\"}} node/24"#,
                  #"{\"credentials\": {\"a\": \"x\\\"}y\", \"b\": \"mysecret\"}} node/24"#] {
            check(t, hides: ["x}y", "}y", "mysecret"], keeps: ["credentials", ": {<key>}} node/24"])
        }
    }

    @Test func theSlashesBeforeAPathAreOne() {
        for (t, want) in [("//Users/kim.sample/Documents", "~/Documents"), ("//Users/sample/Documents", "~/Documents"), ("file:///Users/kim.sample/Documents", "file://~/Documents"), ("file:///Users/sample/Documents", "file://~/Documents"),
                          ("\"//Volumes/Client is full\" ok", "\"/Volumes/<path>\" ok"), ("\"//opt/projects/client is full\" ok", "\"/opt/projects/<path>\" ok"), ("'///Users/kim.sample/Client is full' ok", "'~/<path>' ok"),
                          ("\"//Users/Sample User/Client is full\" ok", "\"~/<path>\" ok"), ("a // b //c", "a // b //c")] {
            #expect(Self.redactor.redact(t) == want)
        }
    }

    /// A scheme's word before what is no key, and what the first pass leaves there.
    @Test func whatFollowsBearerIsReadTheSameTwice() {
        let hostile = Redactor(home: "\(Self.users)user", user: "user", names: ["key"])
        let values = ["~/ab", "a@b/x", "key/z", "x/key", "=a@b", "/a@b", "key", "~/key/ab", "10.0.0.1", "x.key.z", "<address>/x", "~/<path>", "a,b@c", "key@b/x", "/Users/ann","abcdefgh", "<key>LEFT", "<name>LEFT/x"]
        for scheme in ["Bearer", "Basic", "bearer"] {
            for v in values {
                for t in ["\(scheme) \(v)", "see \(scheme)  \(v), ok", "\"\(scheme) \(v)\""] {
                    for r in [Self.redactor, hostile] { check(t, hides: ["LEFT", "abcdefgh"], with: r) }
                }
            }
        }
        #expect(Self.redactor.redact("Bearer a@b/x") == "Bearer <address>/x" && hostile.redact("Basic key/z") == "Basic <name>/z" && Self.redactor.redact("Bearer <key>LEFT") == "Bearer <key>")
        #expect(Self.redactor.redact("Bearer ~/ab") == "Bearer ~/<path>")
    }

    /// "sk-" may stand in the middle of base64 as "eyJ" does.
    @Test func base64ThatLooksLikeAKeyInItsMiddle() {
        #expect(Self.redactor.redact("aB1cD2eF3gH4/" + "sk-5kL6mN7oP8qR9sT0uV1==") == "<key>")
        let s = "aB1cD2eF3gH4iJ5kL6mN7oP8qR9sT0uV1"
        for at in 0...20 {
            for start in ["/sk-", "+sk-", "/ghp_", "+rk_"] {
                // (before a "/" the start must be long enough to be no folder's name, before a "+" only of letters and digits)
                let isTaken = at >= (start.hasPrefix("/") ? 8 : 4)
                check("read " + s.prefix(at) + start + s.dropFirst(at) + "== there", hides: (isTaken ? [String(s.prefix(at))] : []) + [String(s.suffix(12))], keeps: ["read ", " there"])
            }
        }
        // a path before a signed token is none
        #expect(Self.redactor.redact("https://example.com/verify/" + "eyJhbGci" + ".eyJz.dWIi/next") == "https://example.com/verify/<key>/next")
    }

    /// A path or a URL before a key stays; only what is random on both sides of a "/" goes with it.
    @Test func aKeyTakesNoPathWithIt() {
        let ant = "sk-" + "ant-api03-aB1cD2eF3gH4iJ5kL6mN7oP8", hub = "ghp_" + "aB1cD2eF3gH4iJ5kL6mN7oP8", aws = "AKIA" + "0123456789ABCDEF"
        let base = "sk-" + "5kL6mN7oP8qR9sT0uV1==", head = "aB1cD2eF3gH4"
        let cases = [("~/.claude/" + ant, "~/.claude/<key>"), ("~/.claude/" + hub, "~/.claude/<key>"), ("~/.claude/" + aws, "~/.claude/<key>"),
                     ("https://example.com/verify/" + ant + "/next", "https://example.com/verify/<key>/next"),
                     ("https://api.github.com/repos/" + hub + "/pulls", "https://api.github.com/repos/<key>/pulls"),
                     ("https://example.com/v2Api12345/" + ant + "/next", "https://example.com/v2Api12345/<key>/next"),
                     // (a "," begins a word, but not inside a URL's path; after its "?" it does)
                     // (not read on, the key ends before base64's "=")
                     ("https://example.com/a," + head + "/" + base, "https://example.com/a," + head + "/<key>=="),
                     ("https://example.com/a?t=" + head + "/" + base, "https://example.com/a?t=<key>"),
                     (head + "/" + base, "<key>"), (head + "+" + base, "<key>"), ("data=" + head + "/" + base, "data=<key>"),
                     (head + "/" + base + "/next", "<key>/next"), (head + "+" + base + "/next", "<key>/next"), (head + "/" + base + "/xY7zW8vU9tS0", "<key>"),
                     ("claude/" + head + "/" + base, "claude/" + head + "/<key>==")]
        for (t, want) in cases {
            let once = Self.redactor.redact(t)
            #expect(once == want, "\(t)")
            #expect(Self.redactor.redact(once) == want, "\(t), the second time")
        }
    }

    @Test func aSchemeWithEscapedSlashesStays() {
        for (t, want) in [(#"{"url": "https:\/\/user:pass@host.example.test\/x"}"#, #"{"url": "https:\/\/<credentials>@host.example.test\/x"}"#),
                          (#"{"m": "{\"url\": \"https:\\/\\/user:pass@host.example.test\\/x\"}"}"#, #"{"m": "{\"url\": \"https:\\/\\/<credentials>@host.example.test\\/x\"}"}"#)] {
            #expect(Self.redactor.redact(t) == want)
        }
        for t in [#"{"url": "https:\/\/Zquser@host.example.test\/x"}"#, #"{"url": "https:\/\/Zquser:Zqpa\/Zqss@host.example.test\/x"}"#] {
            check(t, hides: ["Zq"], keeps: [#""https:\/\/<"#, #"\/x"}"#])
        }
        // a user with no password, escaped twice: the scheme's and the path's backslashes stay
        check(#"{"m": "{\"url\": \"https:\\/\\/Zquser@host.example.test\\/x\"}"}"#, hides: ["Zq"], keeps: [#"https:\\/\\/<"#, #"\\/x\"}"}"#])
        // (a password may begin with one)
        check(#"Zquser:\/Zqpass@example.test"#, hides: ["Zquser", "Zqpass"])
    }

    // MARK: 7 · changed after it was made

    @Test func aChangedRedactorIsAsOneMadeSo() {
        var g = Seeded(state: 8)
        let homes = ["/Users/kim.sample", "/tmp/u/", "/private/var/zed", "/", "", "\(Self.users)José", "/System/Volumes/Data/srv/kim"], users = ["kim.sample", "zed", "", "a", "José"]
        let names = [[], ["Acme Payroll"], ["Acme", "acme", "ACME Payroll"], ["", "x", "кім"]]
        let text = "/Users/kim.sample/Documents, /private/tmp/u/xy and /var/zed/xy; kim.sample zed a José Jose\u{301} \(Self.users)josé/Documents: ACME Payroll, Acme, КІМ, /srv/kim/xy"
        var r = Redactor(home: "/", user: "", names: [])
        for _ in 0..<300 {
            switch Int.random(in: 0..<3, using: &g) {
            case 0: r.home = homes.randomElement(using: &g)!
            case 1: r.user = users.randomElement(using: &g)!
            default: r.names = names.randomElement(using: &g)!
            }
            #expect(r.redact(text) == Redactor(home: r.home, user: r.user, names: r.names).redact(text))
        }
        r.names.append("Zeta Works")
        #expect(r.redact("ZETA works") == "<name>")
    }
}
