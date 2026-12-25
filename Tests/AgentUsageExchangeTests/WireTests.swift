import CAgentUsageV2
import Foundation
import ProfileCore
import Testing
@testable import AgentUsageExchange

@Suite struct WireTests {
    // MARK: names and times

    @Test func aSeatKeyIsOnlyWhatTheContractAllows() {
        for good in ["anthropic/s-9de432187002a1d3", "openai/local-0123456789abcdef", "anthropic/named-work-2", "a/s-0000000000000000"] { #expect(SeatKey(rawValue: good)?.rawValue == good) }
        for bad in ["", "/", "anthropic", "anthropic/", "anthropic/s-9de432187002a1d", "anthropic/s-9DE432187002a1d3", "anthropic/s-9de432187002a1d3x", "Anthropic/s-9de432187002a1d3",
                    "anthropic/named-", "anthropic/named--x", "../s-9de432187002a1d3", "anthropic/s-9de432187002a1d3/..", "anthropic/ann@example.com", "a\0/s-0000000000000000"] {
            #expect(SeatKey(rawValue: bad) == nil, "\(bad)")
        }
        #expect(SeatKey(rawValue: "anthropic/s-9de432187002a1d3")!.isVendors && !SeatKey(rawValue: "openai/local-0123456789abcdef")!.isVendors)
        #expect(Product(rawValue: "claude") == .claude && Product(rawValue: "a/b") == nil && UsageSource(rawValue: "claude_code") == .claudeCode && UsageSource(rawValue: "a b") == nil)
    }

    @Test func anInstantIsKeptAsItWasWritten() throws {
        let a = try #require(UTCInstant("2026-12-23T09:00:00.120Z")), b = try #require(UTCInstant("2026-12-23T09:00:00.12Z"))
        #expect(a == b && a.hashValue == b.hashValue && a.text != b.text && a.date.timeIntervalSince1970 == 1_798_016_400.12)
        #expect(UTCInstant("2026-12-23T09:00:00.000000001Z")! > UTCInstant("2026-12-23T09:00:00Z")!, "a nanosecond counts")
        #expect(UTCInstant("1969-12-31T23:59:59.5Z")! < UTCInstant("1970-01-01T00:00:00Z")! && UTCInstant("1969-12-31T23:59:59.5Z")!.date.timeIntervalSince1970 == -0.5)
        for bad in ["", "2026-12-23", "2026-12-23T09:00:00", "2026-12-23T09:00:00+00:00", "2026-02-29T00:00:00Z", "2026-13-01T00:00:00Z", "2026-12-23T24:00:00Z", "2026-12-23T09:00:60Z",
                    "2026-12-23T09:00:00.Z", "2026-12-23T09:00:00.1234567890Z", "2026-12-23t09:00:00Z", "0000-01-01T00:00:00Z", "２026-12-23T09:00:00Z"] { #expect(UTCInstant(bad) == nil, "\(bad)") }
        #expect(UTCInstant(Date(timeIntervalSince1970: .nan)) == nil && UTCInstant(Date(timeIntervalSince1970: .infinity)) == nil && UTCInstant(.distantFuture) != nil)
    }

    /// For any moment: its text reads as the same moment to the microsecond, and the calendar is the system's.
    @Test func anyMomentGoesOverAndBack() throws {
        let system = ISO8601DateFormatter()
        for _ in 0..<2000 {
            let whole = Double(Int.random(in: -30_000_000_000...200_000_000_000)), d = Date(timeIntervalSince1970: whole + Double(Int.random(in: 0..<1_000_000)) / 1e6)
            let i = try #require(UTCInstant(d)), again = try #require(UTCInstant(i.text))
            #expect(again == i && abs(i.date.timeIntervalSince(d)) < 1e-4, "\(i)")
            if whole > -12_000_000_000 { #expect(UTCInstant(Date(timeIntervalSince1970: whole))!.text == system.string(from: Date(timeIntervalSince1970: whole))) }      // (before 1582 the system's calendar is another)
        }
    }

    // MARK: records

    @Test func aRecordComesBackAsItWent() throws {
        let seat = SeatKey(rawValue: "anthropic/s-9de432187002a1d3")!, at = UTCInstant("2026-12-23T09:00:00.123456789Z")!
        let digits = "123456789012345678.123456789012345678901234567890"
        func window(_ reset: UsageWindow.Reset) -> UsageWindow {
            UsageWindow(id: "weekly", scope: "model:sonnet-4-5", cadence: .calendarMonth(months: 1, zone: "Europe/Kyiv"), state: .idle, unit: "money", currency: "EUR", used: ExactDecimal(digits),
                        refusal: .outOfCredits, reset: reset, periodId: "p1", observedAt: at, timeBasis: .source, source: .subscriptionAPI)
        }
        let r = UsageRecord(seat: seat, producerVersion: "26.12.1", windows: [window(.notSaid), window(.none), window(.at(at))],
                            credits: [UsageCredit(id: "extra_usage", currency: "USD", used: ExactDecimal("-0.070"), enabled: true, observedAt: at, timeBasis: .capture, source: .claudeCode)],
                            checks: [SourceCheck(source: .claudeCode, outcome: .noPlan, checkedAt: at, failureStage: "exit", nextTryAt: at, throttleScope: .quotaDomain)],
                            pool: UsagePool(id: "shared", basis: .suspected))
        let text = try Wire.text(r), back = try Wire.decode(UsageRecord.self, Data(text.utf8))
        #expect(back == r && back.verifiedIdentity == nil && !text.contains("verifiedIdentity"))
        #expect(back.windows[0].used?.text == digits && back.credits[0].used?.text == "-0.070" && back.checks[0].checkedAt.text == at.text)
        #expect(text.contains(#""resetsAt":null"#) && back.windows.map(\.reset) == [.notSaid, .none, .at(at)], "no reset, and none said, are two things")
        #expect(RefusalReason(word: "a_new_one") == .other)

        // Optional verifiedIdentity round-trips losslessly when present and stays backwards-compatible when absent.
        for mode in ["bracketed", "claimed", "custom_future_mode"] {
            var withIdentity = r
            withIdentity.verifiedIdentity = mode
            let encoded = try Wire.text(withIdentity)
            #expect(encoded.contains(#""verifiedIdentity":"\#(mode)""#))
            let decoded = try Wire.decode(UsageRecord.self, Data(encoded.utf8))
            #expect(decoded == withIdentity && decoded.verifiedIdentity == mode)
        }
        let claudeRecord = try #require(UsageRecord.claude(seat, meters: meters, at: noon, verifiedIdentity: "bracketed"))
        #expect(claudeRecord.verifiedIdentity == "bracketed")
    }

    @Test func whatClaudeSaysAsARecord() throws {
        let at = UTCInstant("2026-12-23T09:00:00Z")!
        func window(_ m: ClaudeMeter) -> UsageWindow? { m.window(observedAt: at, timeBasis: .capture, source: .claudeCode) }
        func three(_ p: Double) -> [String?] { let w = window(ClaudeMeter(.weekly, usedPercent: p)); return [w?.used?.text, w?.limit?.text, w?.remaining?.text] }
        #expect(three(0.07 * 100) == ["7", "100", "93"] && three(61.4) == ["61.4", "100", "38.6"] && three(0) == ["0", "100", "100"] && three(104.5) == ["104.5", "100", "0"])
        #expect(three(99.99999) == ["100", "100", "0"] && three(0.0001) == ["0.0001", "100", "99.9999"])
        #expect(window(ClaudeMeter(.weekly)) == nil && window(ClaudeMeter(.weekly, usedPercent: .nan)) == nil && window(ClaudeMeter(.weekly, usedPercent: -1)) == nil, "nothing said")
        #expect(window(ClaudeMeter(.weekly, refusal: .weeklyLimit))?.refusal == .weeklyLimit && window(ClaudeMeter(.fiveHour, state: .idle))?.reset == UsageWindow.Reset.none)
        #expect(window(ClaudeMeter(.fiveHour, state: .inapplicable, usedPercent: 5))?.used == nil)
        #expect(ClaudeMeter.scope(model: "Sonnet 4.5") == "model:sonnet-4-5" && ClaudeMeter.scope(model: " «Опус» ") == nil && ClaudeMeter.scope(model: "Fable!") == "model:fable")
        // any share: the three add up to the digit
        for _ in 0..<2000 {
            let w = try #require(window(ClaudeMeter(.weekly, usedPercent: .random(in: 0...100))))
            let sum = try #require(Decimal(string: w.used!.text)) + #require(Decimal(string: w.remaining!.text))
            #expect(sum == 100, "\(w)")
        }
    }

    // MARK: what is asked

    /// Each source as the library reads it (wire_v2, "source"): its own home where it names one, else the exchange's.
    @Test func aSourceGoesOverAsItWasNamed() throws {
        let c = UsageExchange.Configuration(owner: URL(fileURLWithPath: "/nonexistent/own"), home: "/nonexistent/home", notificationPrefix: "test", clock: { noon })
        // (a member that is there without a value reads "null")
        func wire(_ s: RefreshRequest.Source, readOnly: Bool = false) throws -> [String: String]? {
            var c = c
            c.isReadOnly = readOnly
            let all = try #require(try JSONSerialization.jsonObject(with: Data(Wire.text(Refresh(.init(s), c, wait: .zero)).utf8)) as? [String: Any])
            return (all["source"] as? [String: Any])?.mapValues { $0 as? String ?? "null" }
        }
        let agy = "/nonexistent/bin/agy"
        #expect(try wire(.antigravity(agy: agy)) == ["kind": "antigravity_cli", "agy": agy, "home": "/nonexistent/home"])
        #expect(try wire(.antigravity(agy: agy, home: "/nonexistent/second home")) == ["kind": "antigravity_cli", "agy": agy, "home": "/nonexistent/second home"])
        #expect(try wire(.antigravity(agy: agy, home: "/nonexistent/second"), readOnly: true) == nil, "nothing is asked")
        #expect(RefreshRequest.Source.antigravity(agy: agy) == .antigravity(agy: agy, home: nil) && RefreshRequest.Source.antigravity(agy: agy, home: "/a") != .antigravity(agy: agy, home: "/b"))
        #expect(RefreshRequest(.antigravity(agy: agy, home: "/a")).product == .antigravity)
        #expect(try wire(.codexSessions(folder: nil)) == ["kind": "codex_sessions", "home": "/nonexistent/home"])
        let work = ClaudeCodeFolder(path: "/nonexistent/.claude-work", isDefault: false, home: "/nonexistent/other"), usual = ClaudeCodeFolder(path: "~/.claude", home: "/nonexistent/other")
        #expect(try wire(.claudeCode(claude: "/c", folder: work)) == ["kind": "claude_code", "claude": "/c", "configDir": "/nonexistent/.claude-work", "home": "/nonexistent/other"])
        #expect(try wire(.claudeCode(claude: "/c", folder: usual)) == ["kind": "claude_code", "claude": "/c", "configDir": "null", "home": "/nonexistent/other"])
    }

    // MARK: what isn't an answer

    /// Whatever stands where an answer should: an error that says so, never a trap.
    @Test func anythingAtAllIsReadOrRefused() throws {
        let good = #"{"resultVersion":1,"seatKey":"anthropic/s-9de432187002a1d3","product":"claude","asOf":"2026-12-23T09:03:00Z","snapshot":{"windows":[{"id":"weekly","scope":"all","cadence":{"kind":"fixed","seconds":604800},"state":"active","unit":"percent","used":"62","limit":"100","resetsAt":"2026-12-27T09:03:00Z","observedAt":"2026-12-23T09:00:00Z","timeBasis":"source","source":"subscription_api","ageSeconds":180,"freshness":"fresh","level":"amber","pace":{"elapsed":42.857,"verdict":"ahead"}}],"credits":[]},"checks":[],"refresh":"not_requested","blocker":null}"#
        let decodedGood = try Wire.decode(UsageResult.self, Data(good.utf8))
        #expect(decodedGood.window("weekly")?.level == .amber && decodedGood.verifiedIdentity == nil)
        #expect(!((try Wire.text(decodedGood)).contains("verifiedIdentity")))

        let withVerified = good.replacingOccurrences(of: #""checks":[]"#, with: #""verifiedIdentity":"bracketed","checks":[]"#)
        let decodedVerified = try Wire.decode(UsageResult.self, Data(withVerified.utf8))
        #expect(decodedVerified.verifiedIdentity == "bracketed")
        let reencoded = try Wire.text(decodedVerified)
        #expect(reencoded.contains(#""verifiedIdentity":"bracketed""#))
        #expect(try Wire.decode(UsageResult.self, Data(reencoded.utf8)) == decodedVerified)
        func refused(_ d: Data) -> Bool {
            do { _ = try Wire.decode(UsageResult.self, d); return false } catch { return error.kind == .undecodable }
        }
        let bytes = Array(good.utf8)
        for n in 0..<bytes.count { #expect(refused(Data(bytes[..<n])), "cut at \(n)") }
        for _ in 0..<2000 {
            var b = bytes
            for _ in 0..<Int.random(in: 1...6) { b[Int.random(in: 0..<b.count)] = .random(in: 0...255) }
            _ = refused(Data(b))
            _ = refused(Data((0..<Int.random(in: 0...64)).map { _ in UInt8.random(in: 0...255) }))
        }
        for (part, other) in [("\"62\"", "62"), ("fixed", "sometimes"), ("2026-12-23T09:00:00Z", "yesterday"), ("claude", "a/b"), ("s-9de4", "x-9de4"), ("180", "-")] {
            #expect(refused(Data(good.replacingOccurrences(of: part, with: other).utf8)), "\(other)")
        }
        #expect(refused(Data(String(repeating: "[", count: 100_000).utf8)))
        // where, never what
        do { _ = try Wire.decode(UsageResult.self, Data(good.replacingOccurrences(of: "\"62\"", with: "\"ann@example.com\"").utf8)); Issue.record("decoded") } catch {
            #expect(error.words.contains("used") && !error.words.contains("ann"), "\(error)")
        }
    }

    @Test func theLibraryRefusesWithAWordNotATrap() throws {
        func said(_ call: Wire.Call, _ text: String?) -> AgentUsageError.Kind? {
            do { _ = try Wire.decode(UsageResult.self, Wire.take(call(text))); return nil } catch { return error.kind }
        }
        let calls: [Wire.Call] = [au_discover, au_v2_seat_key, au_v2_peek, au_v2_list_peer_seats, au_v2_lock_path, au_v2_observe, au_v2_refresh, au_claude_folder_identity]
        for call in calls {
            for text in [nil, "", "{", "[]", "null", "\u{FEFF}{}", "{\"now\":\"x\"", "{\"home\":3}", String(repeating: "{\"a\":", count: 10_000)] as [String?] { #expect(said(call, text) != nil, "\(text?.prefix(20) ?? "NULL")") }
            #expect(said(call, "{\"now\":") == .badInput)
        }
        #expect(throws: AgentUsageError(.internal, "no answer")) { try Wire.take(nil) }
        #expect(throws: AgentUsageError(.badInput, "the request has no JSON form")) { try Wire.text(["now": Double.nan]) }
    }
}
