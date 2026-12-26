import AppLifecycle
@testable import ClaudeAuth
import Foundation
import os
import ProfileCore
import SafeFS
import Testing
@testable import AgentUsageExchange

@Suite struct ExchangeTests {
    /// Signs a folder in, and proves a reading its.
    private func proven(_ e: UsageExchange, _ home: Home, _ p: Person, _ name: String = "work") async throws -> SeatProof {
        let folder = try home.sign(name, p), bracket = try await e.bracket(folder)
        guard case .proven(let proof) = try await e.verify(bracket, said: p.word, others: [folder]) else { throw AgentUsageError(.internal, "not proven") }
        return proof
    }

    // MARK: publishing and looking

    /// One program's measurement is the other's to show, with what it means worked out by the library.
    @Test func whatOneWritesTheOtherReads() async throws {
        let home = try Home(), p = Person(), a = exchange(home, "a"), b = exchange(home, "b", peers: ["a"])
        let proof = try await proven(a, home, p), record = try #require(UsageRecord.claude(proof.seat, meters: meters, at: noon - 180))
        #expect(try await a.publish(record, verifiedBy: proof) == .published)
        let r = try await b.peek(proof.seat), five = try #require(r.window(UsageWindow.fiveHour)), week = try #require(r.window(UsageWindow.weekly))
        #expect(r.seatKey == proof.seat && r.product == .claude && r.asOf.date == noon && r.refresh == .notRequested && r.check(.claudeCode)?.outcome == .ok)
        #expect(five.level == .crimson && week.level == .amber && five.freshness == .fresh && five.ageSeconds == 180 && week.window.used?.text == "62")
        #expect(week.pace?.verdict == .ahead && abs(week.pace!.elapsed - 42.857) < 0.001 && week.pace?.verdict?.surface == .ahead)
        #expect(r.blocker?.window == .fiveHour && r.blocker?.reason == .full && r.blocker?.resetsAt?.date == noon + 7020 && r.blocker?.freshness == .fresh && r.blocker?.also == nil)
        #expect(try Wire.decode(UsageResult.self, Data(Wire.text(r).utf8)) == r, "an app may save a result")
        // whose records a look counts, and that a look makes no folder
        #expect(try await b.peek(proof.seat, scope: .own).snapshot == nil)
        #expect(try await b.peek(proof.seat, scope: .peers).snapshot == r.snapshot)
        #expect(!FileManager.default.fileExists(atPath: home.root("b").path))
        // stale: no level and no pace, and the full limit still holds the seat back until its reset
        let late = try await b.peek(proof.seat, maxAge: .seconds(60))
        #expect(late.window(UsageWindow.weekly)?.level == Level.none && late.window(UsageWindow.weekly)?.pace == nil && late.blocker?.freshness == .stale)
        // who has what
        let seats = try await b.peerSeats()
        #expect(seats.asOf.date == noon && seats.seats == [.init(vendor: "anthropic", product: .claude, seatKey: proof.seat, ageSeconds: 180, freshness: .fresh)])
        #expect(try await a.peerSeats().seats.isEmpty)
        // nothing of the person in the file
        let file = try #require(home.files("a").first.flatMap { home.text("a/" + $0) })
        for word in [p.email, p.name, p.account, p.organization, home.path] { #expect(!file.contains(word)) }
    }

    @Test func aRefusalStopsASeatThatIsntFull() async throws {
        let home = try Home(), e = exchange(home), proof = try await proven(e, home, Person())
        let said = [ClaudeMeter(.fiveHour, usedPercent: 40, resetsAt: noon + 600), ClaudeMeter(.weekly, usedPercent: 80, resetsAt: noon + 86_400, refusal: .weeklyLimit)]
        #expect(try await e.publish(#require(.claude(proof.seat, meters: said, at: noon)), verifiedBy: proof) == .published)
        let r = try await e.peek(proof.seat)
        #expect(r.blocker?.window == .weekly && r.blocker?.reason == .refused && r.blocker?.refusal == .weeklyLimit && r.window(UsageWindow.weekly)?.level == .red)
    }

    @Test func aFailureKeepsTheNumbersAndABusyWordHolds() async throws {
        let home = try Home(), e = exchange(home), p = Person(), proof = try await proven(e, home, p)
        _ = try await e.publish(#require(.claude(proof.seat, meters: meters, at: noon - 60)), verifiedBy: proof)
        // the folder's word is enough to say that asking failed, and never for numbers
        let folder = try #require(try await e.folderProof(home.sign("work", p)))
        #expect(folder.seat == proof.seat && !folder.coversNumbers)
        #expect(try await e.publish(#require(.claude(proof.seat, meters: meters, at: noon)), verifiedBy: folder) == .refused(.notProven))
        #expect(try await e.publish(#require(.failed(proof.seat, source: .subscriptionAPI, outcome: .busy, nextTryAt: noon + 90, at: noon)), verifiedBy: folder) == .published)
        let r = try await e.peek(proof.seat)
        #expect(r.window(UsageWindow.weekly)?.ageSeconds == 60 && r.busyUntil(.subscriptionAPI, now: noon) == noon + 90 && r.busyUntil(.claudeCode, now: noon) == nil)
        #expect(try await e.folderProof(home.sign("out", nil)) == nil)
        #expect(try await e.seat(of: home.sign("out", nil)) == FolderSeat(seatKey: nil, problem: .noRecord))
    }

    @Test func onlyWithAProofOfThatSeat() async throws {
        let home = try Home(), e = exchange(home), proof = try await proven(e, home, Person()), other = try await e.seatKey(for: Person().subject)
        #expect(try await e.publish(#require(.claude(other, meters: meters, at: noon)), verifiedBy: proof) == .refused(.anotherSeat))
        #expect(try await exchange(home, readOnly: true).publish(#require(.claude(proof.seat, meters: meters, at: noon)), verifiedBy: proof) == .refused(.readOnly))
        #expect(home.files("own").isEmpty)
        // what the contract doesn't allow is an error, and says where
        var bad = try #require(UsageRecord.claude(proof.seat, meters: meters, at: noon))
        bad.producerVersion = "not a version"
        let words = await failure { try await e.publish(bad, verifiedBy: proof) }
        #expect(words?.kind == .badInput)
    }

    @Test func providersAndPlaces() async throws {
        let home = try Home(), e = exchange(home), p = Person(), folder = try home.sign("work", p)
        #expect(try await e.providers() == [UsageProvider(vendor: "anthropic", product: .claude, source: .claudeCode, passive: false, verifiedIdentity: true)], "the minimal library: Claude alone")
        let found = try await e.discover(), seat = try await e.seatKey(for: p.subject)
        #expect(found.map(\.folder) == ["~/.claude-work"] && found.first?.seatKey == seat && found.first?.provider.product == .claude)
        #expect(try await e.seat(of: folder) == FolderSeat(seatKey: seat, problem: nil))
        #expect(await failure { try await e.seatKey(for: .account(vendor: "anthropic", id: p.account, organization: nil)) }?.kind == .badInput)
        #expect(await failure { try await e.refresh(.init(.codexSessions(folder: nil))) }?.kind == .unsupported)
        let codex = Product.codex
        #expect(try await e.seatKey(for: .local(vendor: "openai", product: codex, profile: "work")).isVendors == false)
        #expect(!UsageExchange.libraryVersion.isEmpty && UsageExchange.Configuration.commandFolder?.path.hasSuffix("/n-uf-au/v2/cli") == true)
    }

    /// The key of a profile on one machine: always the same for the same names, and another for any other machine or profile.
    @Test func aLocalKeyIsItsMachinesAndProfiles() async throws {
        let home = try Home(), e = exchange(home), codex = Product.codex
        // the contract's own examples (agent-usage's contract/v2/fixtures/identity.json)
        #expect(try await e.localSeatKey(vendor: "openai", product: codex, machineId: "machine-example").rawValue == "openai/local-db307b400c4cdc9c")
        #expect(try await e.localSeatKey(vendor: "google", product: .antigravity, profile: "work", machineId: "machine-example").rawValue == "google/local-5e5747450aa7db43")
        var keys: Set<SeatKey> = []
        for machine in [nil, "machine-a", "machine-b"] {
            for profile in ["default", "work", "work-2"] {
                let key = try await e.localSeatKey(vendor: "openai", product: codex, profile: profile, machineId: machine)
                #expect(try await exchange(home, "other").localSeatKey(vendor: "openai", product: codex, profile: profile, machineId: machine) == key, "the same from any program")
                #expect(key.rawValue.hasPrefix("openai/local-") && !key.isVendors)
                keys.insert(key)
            }
        }
        #expect(keys.count == 9)
        // on this Mac it is what a seat's subject gives
        for (vendor, product, profile) in [("openai", codex, "default"), ("openai", codex, "work"), ("google", Product.antigravity, "default")] {
            #expect(try await e.localSeatKey(vendor: vendor, product: product, profile: profile) == e.seatKey(for: .local(vendor: vendor, product: product, profile: profile)))
        }
        #expect(try await e.localSeatKey(vendor: "openai", product: codex) == e.localSeatKey(vendor: "openai", product: codex, profile: "default"))
        // without a machine the request doesn't name one, not even as null
        #expect(try !Wire.text(LocalSeatKeyRequest(vendor: "openai", product: codex, profile: "default", machineId: nil)).contains("machineId"))
    }

    @Test func aLocalKeyTakesOnlyTheContractsNames() async throws {
        let home = try Home(), e = exchange(home)
        for bad in ["", "OpenAI", "open ai", "-openai", "open/ai", "open_ai", "openaı", String(repeating: "a", count: 33)] {
            #expect(await failure { try await e.localSeatKey(vendor: bad, product: .codex) }?.kind == .badInput, "vendor \"\(bad)\"")
            #expect(await failure { try await e.localSeatKey(vendor: "openai", product: .codex, profile: bad) }?.kind == .badInput, "profile \"\(bad)\"")
        }
        #expect(await failure { try await e.localSeatKey(vendor: "openai", product: .codex, machineId: " ") }?.kind == .badInput, "a machine with no name")
        #expect(try await e.localSeatKey(vendor: String(repeating: "a", count: 32), product: .codex).isVendors == false)
    }

    // MARK: whose it is

    @Test func theThreeLooks() throws {
        let home = try Home(), folder = try home.sign("work", nil), p = Person(), other = Person()
        func verdict(_ before: SignedInAccount?, _ word: SignedInAccount?, _ after: SignedInAccount?, _ others: [SignedInAccount] = []) -> AccountBracket.Refusal? {
            do { _ = try AccountBracket(folder: folder, before: before).verify(word: word, after: after, others: others); return nil } catch { return error }
        }
        #expect(verdict(p.record, p.word, p.record) == nil && verdict(p.record, p.word, p.record, [p.record, other.record]) == nil)
        var shouted = p
        shouted.account = p.account.uppercased(); shouted.email = p.email.uppercased()
        #expect(verdict(p.record, shouted.word, shouted.record) == nil, "the case of an address and of a UUID")
        #expect(verdict(nil, p.word, p.record) == .notKnown && verdict(p.record, nil, p.record) == .notKnown && verdict(p.record, p.record, p.record) == .notKnown, "a record is no program's word")
        #expect(verdict(p.record, p.word, nil) == .switched && verdict(p.record, p.word, other.record) == .switched && verdict(p.record, other.word, other.record) == .switched)
        #expect(verdict(p.record, other.word, p.record) == .mismatch)
        // the same person's other seat, by the same words
        var twin = p
        twin.organization = other.organization
        #expect(verdict(p.record, p.word, p.record, [twin.record]) == .ambiguous && verdict(p.record, p.word, twin.record) == .switched)
        let nameless = SignedInAccount(accountID: p.account, email: p.email, organizationName: p.name, origin: .record)
        #expect(verdict(p.record, p.word, p.record, [nameless]) == .ambiguous && verdict(nameless, p.word, nameless) == .notKnown)
    }

    /// For any change of account around a run, a proof is given only when every look names the one seat.
    @Test func neverForTheWrongSeat() throws {
        let folder = try Home().sign("work", nil), people = (0..<3).map { n in Person(email: "a\(n % 2)@example.com", name: "Lab") }
        for _ in 0..<3000 {
            func some() -> Person? { Bool.random() || Bool.random() ? people.randomElement() : nil }
            let before = some(), word = some(), after = some(), others = (0..<Int.random(in: 0...2)).compactMap { _ in some() }
            let ids = try? AccountBracket(folder: folder, before: before?.record).verify(word: word?.word, after: after?.record, others: others.map(\.record))
            guard let ids else { continue }
            #expect(before == after && ids.account == before?.account && ids.organization == before?.organization && word?.email == before?.email)
            #expect(!others.contains { $0.email == before?.email && $0 != before }, "the word would tell no seat")
        }
    }

    @Test func aFolderThatMovedOnPublishesNothing() async throws {
        let home = try Home(), e = exchange(home), p = Person(), other = Person(), folder = try home.sign("work", p)
        func verdict(_ said: Person, _ others: [AuthFolder] = [], _ change: () throws -> Void = {}) async throws -> BracketVerdict {
            try home.sign("work", p)
            let bracket = try await e.bracket(folder)
            try change()
            return try await e.verify(bracket, said: said.word, others: others)
        }
        #expect(try await verdict(p, [folder]) != .refused(.notKnown))
        #expect(try await verdict(p) { try home.sign("work", other) } == .refused(.switched))
        #expect(try await verdict(p) { try home.sign("work", nil) } == .refused(.switched))
        #expect(try await verdict(other) == .refused(.mismatch))
        var twin = p
        twin.organization = other.organization
        #expect(try await verdict(p, [home.sign("twin", twin)]) == .refused(.ambiguous))
        // proven, and then the folder signs in elsewhere before the write: the library's own last look
        guard case .proven(let proof) = try await verdict(p) else { Issue.record("not proven"); return }
        try home.sign("work", other)
        #expect(try await e.publish(#require(.claude(proof.seat, meters: meters, at: noon)), verifiedBy: proof) == .refused(.identityChanged))
        #expect(home.files("own").isEmpty)
    }

    /// The exchange's own reader says what ClaudeAuth's does, whatever stands where the record should, and again after each change.
    @Test func bothReadersSayTheSame() throws {
        let home = try Home(), folder = try home.sign("work", nil), p = Person(), file = URL(fileURLWithPath: folder.recordPath)
        let own = RecordedAccounts(), auth = FolderRecordReader()
        func same(_ what: String) -> ClaudeCodeAccount? {
            let a = own.account(of: folder)
            #expect(a == auth.account(of: folder) && a == own.account(of: folder), "\(what)")
            return a
        }
        try home.sign("work", p)
        #expect(same("signed in") == p.record)
        for text in [#"{"oauthAccount":{"accountUuid":7,"emailAddress":" ann@example.com ","organizationUuid":"","organizationName":null,"planDisplayName":"Max"},"projects":{"a":[1]}}"#,
                     #"{"oauthAccount":{"organizationName":"Side Lab"}}"#, #"{"oauthAccount":[]}"#, #"{"oauthAccount":null}"#, "{}", "[]", "", "{\"oauthAccount\":{"] {
            try Data(text.utf8).write(to: file, options: .atomic)
            let who = same(text)
            #expect((who != nil) == text.contains("ann@example.com") && who.map { $0 == ClaudeCodeAccount(email: "ann@example.com", plan: "Max", origin: .record) } != false)
        }
        // through a link, as a person who keeps their settings elsewhere has it
        try FileManager.default.removeItem(at: file)
        #expect(same("none") == nil)
        try home.sign("kept", p)
        try FileManager.default.createSymbolicLink(atPath: file.path, withDestinationPath: "../.claude-kept/.claude.json")
        #expect(same("a link") == p.record)
        // not a file: no wait on it
        try FileManager.default.removeItem(at: file)
        #expect(mkfifo(file.path, 0o600) == 0 && same("a pipe") == nil)
    }

    /// Where the two differ: a record another user owns is nobody's here, as in agent-usage. No test can make such a file, so a link
    /// leads to one of root's. It names no account anyway: that it is refused for its owner is what the error says.
    @Test(.enabled(if: geteuid() != 0)) func aRecordOfAnotherUsersIsNotTaken() throws {
        let home = try Home(), folder = try home.sign("work", Person())
        #expect(RecordedAccounts().account(of: folder) != nil)
        try FileManager.default.removeItem(atPath: folder.recordPath)
        try FileManager.default.createSymbolicLink(atPath: folder.recordPath, withDestinationPath: "/etc/hosts")
        var st = stat()
        try #require(stat(folder.recordPath, &st) == 0 && (st.st_mode & S_IFMT) == S_IFREG && st.st_uid == 0)
        #expect(RecordedAccounts().account(of: folder) == nil)
        #expect { try RecordedAccounts.bytes(folder.recordPath) } throws: { ($0 as? FSError)?.step == .notOwned }
        #expect(RecordFile.read(folder.recordPath, max: RecordFile.max) != nil, "ClaudeAuth's doesn't look at the owner")
    }

    // MARK: asking, once for everyone

    @Test func oneAskForTwoPrograms() async throws {
        let home = try Home(), p = Person(), clock: @Sendable () -> Date = { Date() }, folder = try home.sign("work", p), claude = try home.claude(as: p, after: 0.5)
        let a = exchange(home, "a", peers: ["b"], clock: clock), b = exchange(home, "b", peers: ["a"], clock: clock)
        let request = RefreshRequest(.claudeCode(claude: claude, folder: folder), isManual: true, wait: .seconds(20), timeout: .seconds(20))
        async let x = a.refresh(request), y = b.refresh(request)
        let both = try await [x, y]
        #expect(Set(both.map(\.refresh)) == [.refreshed, .reused] && home.runs == 1, "\(both.map(\.refresh)), \(home.runs) runs")
        for r in both { #expect(r.window(UsageWindow.fiveHour)?.window.used == ExactDecimal(33) && r.seatKey != nil && r.degraded == nil) }
        #expect(both.first { $0.refresh == .refreshed }?.published == true)
    }

    @Test func anAskThatMetAnotherAccountIsNobodys() async throws {
        let home = try Home(), p = Person(), other = Person(), folder = try home.sign("work", p), e = exchange(home, clock: { Date() })
        try home.sign("next", other)
        try FileManager.default.copyItem(atPath: home.path + "/.claude-next/.claude.json", toPath: folder.path + "/next.json")
        let r = try await e.refresh(.init(.claudeCode(claude: home.claude(as: p, switching: true), folder: folder), timeout: .seconds(20)))
        #expect(r.degraded == .identityChanged && r.published == false && r.snapshot == nil && home.files("own").isEmpty)
        // asked for a seat the folder isn't on: nothing is asked at all
        let runs = home.runs, seat = try await e.seatKey(for: p.subject)
        let q = try await e.refresh(.init(.claudeCode(claude: home.claude(as: other), folder: folder), seat: seat))
        #expect(q.degraded == .identityChanged && q.refresh == .failed && home.runs == runs)
        // and one that writes nothing asks nothing
        let quiet = try await exchange(home, readOnly: true).refresh(.init(.claudeCode(claude: home.claude(as: other), folder: folder), seat: seat))
        #expect(quiet.refresh == .noSource && home.runs == runs && home.files("own").isEmpty)
    }

    /// One that writes nothing, asked without a seat: what is known of the folder's own, or that there is nothing to ask. Never an error.
    @Test func aReadOnlyAskFindsItsSeatItself() async throws {
        let home = try Home(), p = Person(), e = exchange(home), proof = try await proven(e, home, p), quiet = exchange(home, readOnly: true), claude = try home.claude(as: p)
        _ = try await e.publish(#require(.claude(proof.seat, meters: meters, at: noon - 60)), verifiedBy: proof)
        let written = home.files("own"), folder = try home.sign("work", p)
        let r = try await quiet.refresh(.init(.claudeCode(claude: claude, folder: folder)))
        #expect(r.refresh == .noSource && r.seatKey == proof.seat && r.window(UsageWindow.weekly)?.ageSeconds == 60 && r.published == nil)
        #expect(try await r == quiet.refresh(.init(.claudeCode(claude: claude, folder: folder), seat: proof.seat)), "as when the seat is named")
        // a folder that is signed out, and the products whose seat only their own source can tell
        for (source, product) in [(RefreshRequest.Source.claudeCode(claude: claude, folder: try home.sign("out", nil)), Product.claude),
                                  (.codexSessions(folder: nil), .codex), (.antigravity(agy: "/nonexistent/agy"), .antigravity)] {
            let none = try await quiet.refresh(.init(source))
            #expect(none.refresh == .noSource && none.product == product && none.seatKey == nil && none.snapshot == nil && none.checks.isEmpty && none.asOf.date == noon && none.resultVersion == r.resultVersion)
            #expect(try Wire.decode(UsageResult.self, Data(Wire.text(none).utf8)) == none)
        }
        #expect(home.runs == 0 && home.files("own") == written)
    }

    // MARK: locks

    @Test func theLockIsWhereTheLibraryTakesIt() async throws {
        let home = try Home(), p = Person(), e = exchange(home, clock: { Date() }), folder = try home.sign("work", p), seat = try await e.seatKey(for: p.subject)
        let lock = try await e.lockPath(of: seat), temporary = try TempFolder.path()
        defer { unlink(lock.path) }
        #expect(lock.path == lock.directory + "/anthropic." + seat.rawValue.split(separator: "/")[1] + ".claude.lock" && lock.directory == temporary + "/n-uf-au/v2/locks")
        let held = try #require(try await e.holdRefreshes(of: seat))
        #expect(held.path == lock.path)
        #expect(try await e.holdRefreshes(of: seat) == nil, "one at a time")
        let ask = RefreshRequest(.claudeCode(claude: try home.claude(as: p), folder: folder), isManual: true, wait: .milliseconds(1300), timeout: .seconds(20))
        #expect(try await e.refresh(ask).refresh == .inProgress && home.runs == 0, "kept out while it is held")
        held.release(); held.release()
        #expect(try await e.refresh(ask).refresh == .refreshed && home.runs == 1)
        // a link in the lock's place is never followed
        let seat2 = try await e.seatKey(for: Person().subject), path2 = try await e.lockPath(of: seat2).path
        #expect(symlink(home.path + "/victim", path2) == 0)
        defer { unlink(path2) }
        #expect(await failure { try await e.holdRefreshes(of: seat2) }?.kind == .internal && !FileManager.default.fileExists(atPath: home.path + "/victim"))
    }

    @Test func aSignInLocksInTheSameFolder() async throws {
        let home = try Home(), e = exchange(home), folder = try home.sign("work", nil), locks = try await e.signInLocks()
        #expect(try await e.lockPath(of: e.seatKey(for: Person().subject)).directory == locks.path)
        let signIn = ClaudeSignIn(folder: folder, wanted: nil, tools: .system, claude: "/nonexistent/claude", confirm: { _ in nil }, work: home.root("work"), locks: locks)
        #expect(signIn.lockURL.deletingLastPathComponent().path == locks.path && signIn.lockURL.lastPathComponent == "signin-\(ClaudeSignIn.lockKey(folder)).lock")
    }

    // MARK: hearing

    @Test func aChangeIsHeardByItsOwnOnly() async throws {
        let home = try Home(), prefix = "test.\(UUID().uuidString)", a = exchange(home, "a", prefix: prefix), b = exchange(home, "b", peers: ["a"], prefix: prefix), apart = exchange(home, "c")
        let heard = b.changes, own = a.changes, elsewhere = apart.changes
        let proof = try await proven(a, home, Person())
        _ = try await a.publish(#require(.claude(proof.seat, meters: meters, at: noon)), verifiedBy: proof)
        #expect(await first(heard) == proof.seat)
        #expect(await first(own) == proof.seat)
        // what isn't a seat's key is nobody's word; a notice that names none may be about any seat asked about
        let center = DistributedNotificationCenter.default(), name = Notification.Name(prefix + ".agent-usage.changed"), again = b.changes
        center.postNotificationName(name, object: "../../etc", userInfo: nil, deliverImmediately: true)
        _ = try await b.peek(proof.seat)
        center.postNotificationName(name, object: nil, userInfo: nil, deliverImmediately: true)
        #expect(await first(again) == proof.seat)
        // the streams end with the exchange, and one asked for afterwards has ended
        await apart.close()
        #expect(await first(elsewhere) == nil, "another prefix heard nothing")
        #expect(await first(apart.changes) == nil)
    }
    private func first(_ s: AsyncStream<SeatKey>) async -> SeatKey? {
        await withTaskGroup(of: SeatKey?.self) { g in
            g.addTask { var i = s.makeAsyncIterator(); return await i.next() }
            g.addTask { try? await Task.sleep(for: .seconds(10)); return nil }
            defer { g.cancelAll() }
            return await g.next() ?? nil
        }
    }

    // MARK: ending

    @Test func nothingBeginsOnceItIsClosed() async throws {
        let home = try Home(), e = exchange(home), proof = try await proven(e, home, Person()), record = try #require(UsageRecord.claude(proof.seat, meters: meters, at: noon))
        await e.close(); await e.close()
        #expect(await failure { try await e.publish(record, verifiedBy: proof) }?.kind == .closed)
        #expect(await failure { try await e.peek(proof.seat) }?.kind == .closed)
        #expect(await failure { try await e.refresh(.init(.claudeCode(claude: "/x", folder: home.sign("work", nil)))) }?.kind == .closed)
        #expect(home.files("own").isEmpty)
    }

    /// The app's own gate stops the writes, and looks go on.
    @Test func theAppsGateStopsItsWrites() async throws {
        let home = try Home(), gate = LifecycleGate(), e = exchange(home, gate: gate), proof = try await proven(e, home, Person())
        #expect(try await e.publish(#require(.claude(proof.seat, meters: meters, at: noon)), verifiedBy: proof) == .published)
        await gate.drain()
        #expect(await failure { try await e.publish(#require(.claude(proof.seat, meters: meters, at: noon + 1)), verifiedBy: proof) }?.kind == .closed)
        #expect(try await e.peek(proof.seat).snapshot != nil)
    }

    /// Any number of writers under way: after `close` returned, the folder can go and stays gone.
    @Test func afterCloseNoFileIsWritten() async throws {
        for _ in 0..<10 {
            let home = try Home(), e = exchange(home), proof = try await proven(e, home, Person())
            let writers = (0..<20).map { n in
                Task { while !Task.isCancelled { guard (try? await e.publish(.claude(proof.seat, meters: meters, at: noon - Double(n))!, verifiedBy: proof)) != nil else { return } } }
            }
            try await Task.sleep(for: .milliseconds(.random(in: 0...20)))
            await e.close()
            try? FileManager.default.removeItem(at: home.root("own"))
            try await Task.sleep(for: .milliseconds(20))
            #expect(!FileManager.default.fileExists(atPath: home.root("own").path))
            writers.forEach { $0.cancel() }
        }
    }

    /// An ask that waits for another program hears the end within its slice, not after its whole wait.
    @Test func closeDoesNotWaitForAnotherProgram() async throws {
        let home = try Home(), p = Person(), folder = try home.sign("work", p), a = exchange(home, "a", clock: { Date() }), b = exchange(home, "b", clock: { Date() })
        let seat = try await a.seatKey(for: p.subject), held = try #require(try await a.holdRefreshes(of: seat)), claude = try home.claude(as: p)
        defer { held.release(); unlink(held.path) }
        let asking = Task { await failure { try await b.refresh(.init(.claudeCode(claude: claude, folder: folder), isManual: true, wait: .seconds(60))) } }
        try await Task.sleep(for: .milliseconds(200))
        let began = ContinuousClock.now
        await b.close()
        #expect(ContinuousClock.now - began < .seconds(10))
        #expect(await asking.value?.kind == .closed && home.runs == 0)
    }

    @Test func aCancelledCallIsTheCallersOwn() async throws {
        let home = try Home(), e = exchange(home), seat = try await e.seatKey(for: Person().subject)
        let late = Task { while !Task.isCancelled { await Task.yield() }; return await failure { try await e.peek(seat) } }
        late.cancel()
        #expect(await late.value?.kind == .cancelled)
        #expect(try await e.peek(seat).snapshot == nil, "and the exchange goes on")
    }

    @Test func blockingWorkIsOneAtATimeAndOffTheMainThread() async throws {
        let io = BlockingIO("test"), inside = OSAllocatedUnfairLock(initialState: (now: 0, most: 0))
        try await withThrowingTaskGroup(of: Bool.self) { g in
            for _ in 0..<50 {
                g.addTask {
                    try await io.run {
                        inside.withLock { $0.now += 1; $0.most = max($0.most, $0.now) }
                        defer { inside.withLock { $0.now -= 1 } }
                        return Thread.isMainThread
                    }
                }
            }
            for try await main in g { #expect(!main) }
        }
        #expect(inside.withLock { $0.most } == 1)
    }

    /// This very program: linked with the minimal library, it holds the exchange and no direct read.
    @Test func thisProgramHoldsNoDirectRead() throws {
        var info = Dl_info()
        #expect(dladdr(#dsohandle, &info) != 0)
        let nm = Process(), out = Pipe()
        nm.executableURL = URL(fileURLWithPath: "/usr/bin/nm"); nm.arguments = ["-gU", String(cString: info.dli_fname)]; nm.standardOutput = out; nm.standardError = FileHandle.nullDevice
        try nm.run()
        let text = String(decoding: out.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        nm.waitUntilExit()
        let ours = Set(text.split(whereSeparator: \.isWhitespace).filter { $0.hasPrefix("_au_") }.map { String($0.dropFirst()) })
        #expect(ours == ["au_version", "au_free", "au_providers", "au_discover", "au_v2_seat_key", "au_v2_local_seat_key", "au_v2_peek", "au_v2_list_peer_seats", "au_v2_lock_path", "au_v2_observe", "au_v2_refresh",
                         "au_claude_folder_identity"])
    }
}
