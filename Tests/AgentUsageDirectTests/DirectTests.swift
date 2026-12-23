import AgentUsageExchange
import AppLifecycle
import ClaudeAuth
import Foundation
import os
import ProfileCore
import Testing
@testable import AgentUsageDirect

@Suite struct CredentialTests {
    /// However it is printed, looked into or put in a text: the token isn't there.
    @Test func aCredentialSaysNothing() throws {
        let c = try #require(DirectCredential(sample, expiresAt: start, plan: "max"))
        var dumped = ""
        dump(c, to: &dumped); dump(DirectSignIn.signedIn(c), to: &dumped)
        for t in ["\(c)", String(reflecting: c), "\(DirectSignIn.signedIn(c))", "\([c])", dumped, "\(Mirror(reflecting: c).children.map(\.value))"] {
            #expect(!t.contains(sample) && !t.contains("sample-access"), "\(t)")
        }
        #expect(c.withAccessToken { $0 } == sample && c.keyHash8 == AuthFolder.sha8(sample))
        #expect(c.metadata == SignInMetadata(keyHash8: AuthFolder.sha8(sample), expiresAt: start, plan: "max") && DirectSignIn.signedIn(c).login == .signedIn(c.metadata!))
        #expect(DirectSignIn.notFound.login == .notFound && DirectSignIn.denied.login == .denied && DirectSignIn.unreadable.login == .unreadable)
        #expect(StoredCredential(Store()).read(AuthFolder(path: "/x"), user: "ann") == .signedIn(c.metadata!.expiresAt == nil ? c.metadata! : SignInMetadata(keyHash8: c.keyHash8, expiresAt: start + 28_800, plan: "max")!))
        // nothing that would break out of a header
        for bad in ["", "a b", "a\r\nX: y", "a\0b", "токен"] { #expect(DirectCredential(bad) == nil) }
        #expect(DirectCredential(sample, expiresAt: Date(timeIntervalSince1970: .infinity))?.expiresAt == nil)
    }
}

@Suite struct ReadTests {
    @Test func aReadGoesThroughTheAppsStoreAndNetwork() async throws {
        let w = try World(), reader = try await w.open(saved: false)
        let r = try await reader.read(DirectReadRequest(timeoutSecs: 12, source: "endpoint", profile: true))
        #expect(r.outcome == .ok && r.usage?.fiveHour == 41.5 && r.usage?.weekly == 12 && r.usage?.source == "endpoint" && r.failure == nil && r.signInKey == AuthFolder.sha8(sample))
        #expect(r.profile?.accountId == Provider.account && r.profile?.organizationName == "Side Lab" && r.profile?.plan?.verdict == .paid && r.profile?.plan?.hasMax == true)
        #expect(w.store.reads == 1 && !w.store.askedOnMain && w.provider.requests.count == 2)
        for q in w.provider.requests {
            #expect(q.url.scheme == "https" && q.timeout == 12 && q.maxBody == 1 << 20 && q.credential?.withAccessToken { $0 } == sample)
            #expect(q.headers.contains { $0.name.lowercased() == "user-agent" && $0.value == "example/1.0" } && !"\(q)".contains(sample) && !q.headers.contains { $0.value.contains(sample) })
        }
        #expect(!"\(r)".contains(sample))
    }

    @Test func everyWayItFailsHasAName() async throws {
        let w = try World(), reader = try await w.open(saved: false)
        func outcome() async throws -> (DirectReadResult.Outcome, ReadFailure?) { let r = try await reader.read(DirectReadRequest()); return (r.outcome, r.failure) }
        let cases: [(Provider.Answer, DirectReadResult.Outcome, ReadFailure)] = [
            (Provider.status(401), .signInRejected, .signInRejected), (Provider.status(429), .busy, .busy), (Provider.status(500), .http, .http(500)), (Provider.status(200), .unexpectedReply, .unexpectedReply),
            ({ _ in .failure(.offline) }, .offline, .offline), ({ _ in .failure(.timedOut) }, .network, .network("timed out")),
            ({ _ in .failure(.other("tls")) }, .network, .network("tls")), (Provider.status(-5), .network, .network("bad status")), (Provider.status(.max), .network, .network("bad status")),
        ]
        for (answer, o, f) in cases {
            w.provider.set(answer)
            let got = try await outcome()
            #expect(got.0 == o && got.1 == f, "\(got)")
        }
        let busy = try await { w.provider.set(Provider.status(429)); return try await reader.read(DirectReadRequest(backoffSecs: 120)) }()
        #expect(busy.backoffSecs == 240 && busy.nextTry.map { $0 > start } == true)
        w.provider.set(Provider.usual)
        for (s, o) in [(DirectSignIn.notFound, DirectReadResult.Outcome.noSignIn), (.denied, .denied), (.unreadable, .unreadable)] {
            w.store.set(s)
            #expect(try await outcome().0 == o)
        }
        #expect(await failure { try await reader.read(DirectReadRequest(backoffSecs: .nan)) }?.kind == .badInput)
    }

    /// A cache's folder shared by several programs: another account's token files nothing under the seat.
    @Test func aTokenOfAnotherAccountReadsNothing() async throws {
        let w = try World(), reader = try await w.open(saved: false)
        func read(_ account: String) async throws -> DirectReadResult {
            try await reader.read(DirectReadRequest(cache: .init(dir: w.scratch.path + "/cache", key: "seat", account: account, organization: Provider.organization)))
        }
        #expect(try await read("someone-else").outcome == .otherSeat)
        #expect(try await read(Provider.account).outcome == .ok)
        let again = try await read(Provider.account)
        #expect(again.fromCache && again.usage?.fiveHour == 41.5)
    }

    /// A transport that never answers, and forgets its time limit: the read still ends, and so does the close.
    @Test func aTransportThatHangsEndsWithTheReader() async throws {
        let w = try World(), reader = try await w.open(saved: false), cancelled = OSAllocatedUnfairLock(initialState: false)
        w.provider.set { _ in
            do { try await Task.sleep(for: .seconds(600)) } catch { cancelled.withLock { $0 = true } }
            return .failure(.other("cancelled"))
        }
        let reading = Task { try await reader.read(DirectReadRequest(timeoutSecs: 300)) }
        while w.provider.requests.isEmpty { try await Task.sleep(for: .milliseconds(5)) }
        let began = ContinuousClock.now
        await reader.close()
        #expect(ContinuousClock.now - began < .seconds(5))
        // (the read doesn't wait for the transport to hear it)
        while !cancelled.withLock({ $0 }), ContinuousClock.now - began < .seconds(5) { try await Task.sleep(for: .milliseconds(5)) }
        #expect(cancelled.withLock { $0 })
        #expect(try await reading.value.outcome == .network)
        #expect(await failure { try await reader.read(DirectReadRequest()) }?.kind == .closed)
        let v = try World(), other = try await v.open(saved: false)
        v.provider.set { _ in try? await Task.sleep(for: .seconds(600)); return .failure(.offline) }
        #expect(try await other.read(DirectReadRequest(timeoutSecs: 0.1)).failure == .network("timed out"))
    }

    /// A transport that goes on when its task is cancelled: the read ends all the same, at once, by the caller's word or by the close;
    /// and the answer that comes later changes nothing.
    @Test func aTransportThatIgnoresCancellationHoldsNobody() async throws {
        for closing in [false, true] {
            let w = try World(), reader = try await w.open(saved: false), held = Task.detached { try? await Task.sleep(for: .seconds(8)) }, ended = OSAllocatedUnfairLock(initialState: false)
            w.provider.set { r in
                await held.value
                defer { ended.withLock { $0 = true } }
                return await Provider.usual(r)
            }
            let reading = Task { try await reader.read(DirectReadRequest(timeoutSecs: 300)) }
            while w.provider.requests.isEmpty { try await Task.sleep(for: .milliseconds(5)) }
            let began = ContinuousClock.now
            if closing { await reader.close() } else { reading.cancel() }
            let r = try await reading.value
            #expect(ContinuousClock.now - began < .seconds(4) && !ended.withLock { $0 }, "closing: \(closing)")
            #expect(r.outcome == .network && r.usage == nil && w.provider.requests.count == 1)
            held.cancel()
            while !ended.withLock({ $0 }), ContinuousClock.now - began < .seconds(8) { try await Task.sleep(for: .milliseconds(5)) }
            #expect(ended.withLock { $0 })
        }
    }

    // MARK: publishing it

    @Test func theProvidersOwnWordProvesTheSeat() async throws {
        let w = try World(), reader = try await w.open(saved: false)
        #expect(try await reader.proof(of: reader.read(DirectReadRequest())) == nil, "nobody was asked whose it is")
        let r = try await reader.read(DirectReadRequest(profile: true)), proof = try #require(try await reader.proof(of: r)), reading = try #require(r.usage)
        #expect(proof.coversNumbers)
        #expect(try await proof.seat == w.exchange.seatKey(for: .account(vendor: "anthropic", id: Provider.account, organization: Provider.organization)))
        #expect(try await w.exchange.publish(#require(reading.record(for: proof.seat, withCredits: true)), verifiedBy: proof) == .published)
        let seen = try await w.exchange.peek(proof.seat)
        #expect(seen.window(UsageWindow.fiveHour)?.window.used == ExactDecimal("41.5") && seen.window(UsageWindow.fiveHour)?.window.source == .subscriptionAPI)
    }

    @Test func aReadingAsARecord() throws {
        let seat = SeatKey(rawValue: "anthropic/s-9de432187002a1d3")!
        var u = DirectReading(fiveHour: 0, weekly: 61.4, weeklyResets: start + 60, fetchedAt: start, source: "endpoint",
                              scoped: [.init(name: "Sonnet 4.5", percent: 5, resetsAt: nil), .init(name: "Sonnet 4-5", percent: 9, resetsAt: nil), .init(name: "—", percent: 9, resetsAt: nil)],
                              credits: .init(enabled: true, used: ExactDecimal("6.40"), cap: ExactDecimal("50"), currency: "usd"))
        let r = try #require(u.record(for: seat, withCredits: true))
        #expect(r.windows.map(\.scope) == ["all", "all", "model:sonnet-4-5"] && r.windows[0].state == .idle && r.windows[2].used == ExactDecimal(5) && r.windows.allSatisfy { $0.timeBasis == .source })
        #expect(r.credits.first?.used?.text == "6.40" && r.credits.first?.currency == "USD" && r.checks.first?.outcome == .ok)
        #expect(u.record(for: seat, withCredits: false)?.credits.isEmpty == true)
        u.credits?.currency = nil
        #expect(u.record(for: seat, withCredits: true)?.credits.first?.used == nil, "no currency, no amount")
        #expect(DirectReading(fetchedAt: start, source: "x").record(for: seat, withCredits: true) == nil)
        #expect(DirectReading(weekly: 5, fetchedAt: start, source: "x", noFiveHour: true).record(for: seat, source: .claudeCode, withCredits: true)?.windows.first?.state == .inapplicable)
    }
}

@Suite struct ReaderTests {
    /// From the first tick to numbers, the credential staying inside.
    @Test func fromATickToNumbers() async throws {
        let w = try World(), reader = try await w.open()
        #expect(reader.start == .new)
        let first = try await reader.tick(), generation = try #require(first.readsSignIn)
        #expect(first.inFlight && w.store.reads == 0, "the reader decides, the app performs")
        let second = try await reader.readSignIn(generation: generation), request = try #require(second.fetches)
        #expect(!second.actions.contains(.keepSignIn) && request.key == AuthFolder.sha8(sample) && request.asked == start)
        // (the app looks the account up from the same read)
        let (result, step) = try await reader.fetchUsage(request, profile: true)
        #expect(result?.outcome == .ok && step.state == "ok" && !step.failing)
        let profile = try #require(result?.profile)
        _ = try await reader.handle(.lookupAnswer(email: profile.email, request, expected: "ann@example.com", now: start, account: profile.accountId, organization: profile.organizationId))
        let v = try await reader.view()
        #expect(v.stateKind == .ok && v.usage?.fiveHour == 41.5 && v.numbersOwner == "ann@example.com" && v.numbersAccount == Provider.account && v.timing.poll == 300 && !v.inFlight)
        #expect(v.kept == .signedIn(key: request.key, expiresAt: start + 28_800, plan: "max") && w.store.reads == 1)
        #expect(try await reader.proofOfNumbers()?.coversNumbers == true)
        // one more read uses the credential it kept
        _ = try await reader.read(DirectReadRequest())
        #expect(w.store.reads == 1)
        #expect(try await !reader.snapshot().contains(sample))
        #expect(try await reader.renews(in: nil))
        #expect(try await !reader.mayRenewByItself(autoRenew: false, folderNow: nil, lastAttempt: nil))
        #expect(try await reader.mayRenewByItself(autoRenew: true, folderNow: Seat(account: Provider.account, linkedAt: start), lastAttempt: nil))
        // the folder is another's now: the credential goes, and a read asked for with it is answered, not left open
        _ = try await reader.handle(.folderMoved(now: start + 1))
        let gone = try await reader.fetchUsage(request)
        #expect(gone.result == nil && w.provider.requests.count == 3)
    }

    /// Signed out, or the store refuses: the token kept from before is let go with that look, and nothing asks with it again.
    @Test func aSignInThatIsGoneIsNotUsedAgain() async throws {
        for (now, outcome) in [(DirectSignIn.notFound, DirectReadResult.Outcome.noSignIn), (.denied, .denied), (.unreadable, .unreadable)] {
            let w = try World(), reader = try await w.open(saved: false)
            let generation = try #require(try await reader.tick().readsSignIn), request = try #require(try await reader.readSignIn(generation: generation).fetches)
            #expect(try await reader.read(DirectReadRequest()).outcome == .ok)
            #expect(w.store.reads == 1 && w.provider.requests.count == 1, "it reads with the one it kept")
            w.store.set(now)
            #expect(try await reader.readSignIn(generation: generation).fetches == nil)
            #expect(try await reader.view().kept == KeptSignIn(now))
            let r = try await reader.read(DirectReadRequest())
            #expect(r.outcome == outcome && r.usage == nil && r.signInKey == nil, "\(now): \(r.outcome)")
            #expect(try await reader.fetchUsage(request).result == nil)
            #expect(w.store.reads == 3 && w.provider.requests.count == 1, "\(now): the store is asked, the provider isn't")
            // the next sign-in is kept as the first was
            w.store.set(.signedIn(DirectCredential(sample + "-next")!))
            _ = try await reader.readSignIn(generation: generation)
            #expect(try await reader.read(DirectReadRequest()).signInKey == AuthFolder.sha8(sample + "-next") && w.store.reads == 4)
        }
    }

    @Test func aReadThatFailsIsToldToTheReader() async throws {
        let w = try World(), reader = try await w.open(saved: false)
        let generation = try #require(try await reader.tick().readsSignIn), request = try #require(try await reader.readSignIn(generation: generation).fetches)
        w.provider.set { _ in .failure(.offline) }
        let (result, step) = try await reader.fetchUsage(request)
        #expect(result?.failure == .offline && step.failing, "\(step)")
        w.store.set(.denied)
        let denied = try await World().open(saved: false)
        #expect(try await denied.handle(.signInRead(.denied, generation: 0, now: start)).state == "denied")
    }

    /// The library takes every event as this module writes it, and refuses one that isn't, changing nothing.
    @Test func everyEventIsOneTheLibraryTakes() async throws {
        let w = try World(), reader = try await w.open(saved: false), r = ReaderRequest(key: "74036f34", generation: 0, asked: start), seat = Seat(account: "a", organization: "o", email: "ann@example.com", linkedAt: start, was: "x")
        let u = DirectReading(fiveHour: 1, fiveHourResets: start + 60, weekly: 2, weeklyResets: start + 600, fetchedAt: start, source: "endpoint", scoped: [.init(name: "Fable", percent: 3, resetsAt: start)],
                              credits: .init(enabled: true, used: ExactDecimal("0.070"), cap: ExactDecimal("5"), currency: "USD", out: false, spentAt: start))
        let failures: [ReadFailure] = [.signInRejected, .busy, .http(500), .offline, .network("x"), .unexpectedReply, .signInGone, .noLimits]
        let events: [ReaderEvent] = [
            .tick(now: start, statusLine: u, folderThere: false), .folderLooked(changed: true, seen: seat, now: start), .folderLooked(changed: false, seen: nil, now: start), .profile(linked: seat, poll: 60),
            .relinked(folderMoved: true, now: start), .folderMoved(now: start), .readNow, .refreshRequested, .adopt(u, loginEmail: "a", owner: "b", plan: "c", renewNote: "d", ownerAccount: "e", ownerOrganization: "f"),
            .adopt(u), .adoptNoPlan(since: start), .signInRecordChanged(now: start, floor: 5), .usageAnswer(u, r, now: start), .usageAnswer(nil, r, now: start),
            .lookupAnswer(email: "a", r, expected: "b", now: start, account: "c", organization: "d"), .lookupAnswer(email: nil, r, expected: nil, now: start),
            .accountFound(email: "a", key: "b", expected: nil, now: start, account: "c", organization: "d"), .lookupFailed(now: start),
            .planLooked(PlanFacts(orgType: "claude_max", hasMax: true, verdict: .paid), r, now: start), .planLooked(nil, r, now: start), .numbers(u, now: start), .renewRefused(note: "n"), .renewStarted(note: "n"),
            .renewEnded(note: "n", generation: 0), .written, .signInRead(.signedIn(key: "k", expiresAt: nil, plan: nil), generation: 0, now: start), .signInRead(.notFound, generation: 0, now: start),
            .signInRead(.denied, generation: 0, now: start), .signInRead(.unreadable, generation: 0, now: start), .stop,
        ] + failures.map { .usageFailed($0, r, now: start) }
        for e in events {
            let step = await { () async -> Result<ReaderStep, AgentUsageError> in do throws(AgentUsageError) { return .success(try await reader.handle(e)) } catch { return .failure(error) } }()
            guard case .success(let s) = step else { Issue.record("\(e): \(step)"); continue }
            #expect(!s.actions.contains { if case .other = $0 { true } else { false } }, "\(s)")
            _ = try await reader.view()
        }
        let before = try await reader.snapshot()
        #expect(await failure { try await reader.handle(.tick(now: Date(timeIntervalSince1970: .nan))) }?.kind == .badInput)
        #expect(await failure { try await reader.handle(.usageAnswer(nil, ReaderRequest(key: "k", generation: -1, asked: start), now: start)) }?.kind == .badInput)
        #expect(await failure { try await reader.view(at: Date(timeIntervalSince1970: .infinity)) }?.kind == .badInput)
        #expect(try await reader.snapshot() == before)
    }

    // MARK: the next start

    /// A program that went away in the middle of a read: the next one doesn't wait for its answer.
    @Test func aReadUnderWayIsMadeAgainAfterARestart() async throws {
        let w = try World(), one = try await w.open()
        #expect(try await one.tick().inFlight)
        try await one.save()
        #expect(w.scratch.names == ["reader.json"])
        let two = try await w.open()
        #expect(two.start == .resumed)
        #expect(try await !two.view().inFlight)
        #expect(try await two.tick().readsSignIn != nil)
        // numbers stay
        let request = try #require(try await two.readSignIn(generation: two.view().generation).fetches)
        _ = try await two.fetchUsage(request)
        await two.close()
        let three = try await w.open()
        #expect(three.start == .resumed)
        #expect(try await three.view().held?.usage.weekly == 12, "held until its account is known")
        #expect(w.scratch.text("reader.json")?.contains(sample) == false)
    }

    /// Whatever became of the saved file, the reader starts; and the start after it doesn't meet the trouble again.
    @Test func anySavedFileStartsAReader() async throws {
        let w = try World(), saved = try await { () async throws -> Data in let r = try await w.open(saved: false); _ = try await r.tick(); return try await Data(r.snapshot().utf8) }()
        var broken: [Data] = [Data(), Data("null".utf8), Data("{}".utf8), Data("[]".utf8), Data(#"{"nope":1}"#.utf8), Data(#"{"error":"x"}"#.utf8), Data([0xFF, 0xFE, 0]), saved + Data([0]), saved.dropLast(),
                              Data(String(repeating: "{\"a\":", count: 100_000).utf8)]
        for _ in 0..<60 { broken.append(saved.prefix(.random(in: 0..<saved.count))) }
        for b in broken {
            w.scratch.put("reader.json", b)
            let r = try await w.open()
            guard case .healed(let why) = r.start else { Issue.record("\(r.start) from \(String(decoding: b.prefix(40), as: UTF8.self))"); continue }
            #expect(why.kind != .closed && !why.words.contains(w.scratch.path))
            #expect(try await r.tick().readsSignIn != nil, "it reads")
            #expect(w.scratch.names == ["reader.corrupt.json"] && FileManager.default.contents(atPath: w.scratch.path + "/reader.corrupt.json") == b, "put aside as it was")
            #expect(try await w.open().start == .new)
            await r.close()
            #expect(try await w.open().start == .resumed)
        }
        // any bytes changed: resumed or healed, never a trap
        for _ in 0..<150 {
            var b = Array(saved)
            for _ in 0..<Int.random(in: 1...4) { b[.random(in: 0..<b.count)] = .random(in: 0x20...0x7E) }
            w.scratch.put("reader.json", Data(b))
            #expect(try await w.open().start != .new)
        }
        // one that can't be read at all is left where it is, and the next save replaces it
        unlink(w.scratch.path + "/reader.json")
        #expect(symlink("/etc/hosts", w.scratch.path + "/reader.json") == 0)
        let linked = try await w.open()
        guard case .healed = linked.start else { Issue.record("\(linked.start)"); return }
        try await linked.save()
        #expect(try await w.open().start == .resumed)
    }

    @Test func aFolderThatIsGoneIsNotMadeAgain() async throws {
        let w = try World(), r = try await w.open()
        try FileManager.default.removeItem(atPath: w.scratch.path)
        #expect(await failure { try await r.save() }?.kind == .internal)
        await r.close()
        #expect(!FileManager.default.fileExists(atPath: w.scratch.path))
        #expect(try await w.open().start == .new)
    }

    @Test func whatTheLibraryDoesntTakeIsAnErrorNotATrap() async throws {
        let w = try World()
        var odd = ReaderTiming(poll: -1)
        #expect(await failure { try await w.open(timing: odd) }?.kind == .badInput)
        odd.poll = .nan
        #expect(await failure { try await w.open(timing: odd) }?.kind == .badInput)
    }

    // MARK: ending

    @Test func closingSavesUnlessItMayNot() async throws {
        let w = try World(), r = try await w.open()
        await r.close(saving: false)
        #expect(w.scratch.names.isEmpty)
        #expect(await failure { try await r.tick() }?.kind == .closed)
        #expect(await failure { try await r.save() }?.kind == .closed)
        let two = try await w.open()
        async let a: Void = two.close(), b: Void = two.close()
        _ = await (a, b)
        #expect(w.scratch.names == ["reader.json"])
        // the app's gate closed first: its data may be gone already
        let gate = LifecycleGate(), x = try World(gate: gate), late = try await x.open()
        await gate.drain()
        await late.close()
        #expect(x.scratch.names.isEmpty)
        let quiet = try World(readOnly: true), q = try await quiet.open()
        try await q.save(); await q.close()
        #expect(quiet.scratch.names.isEmpty)
    }

    /// From the moment `close` is asked for, not from when its work begins: neither the store nor the provider is asked.
    @Test func nothingIsReadOnceItIsClosing() async throws {
        for _ in 0..<50 {
            let w = try World(), reader = try await w.open(saved: false)
            let (read, signIn) = await reader.askedWhileClosing()
            #expect(read?.kind == .closed && signIn?.kind == .closed && w.store.reads == 0 && w.provider.requests.isEmpty, "\(String(describing: read)), \(String(describing: signIn))")
        }
    }
}

extension DirectReader {
    /// Three tasks of this actor's own, which it takes in their order: `close`, and two calls before the task that `close` begins.
    fileprivate func askedWhileClosing() async -> (AgentUsageError?, AgentUsageError?) {
        let ending = Task { await close() }
        let read = Task { () async -> AgentUsageError? in do throws(AgentUsageError) { _ = try await self.read(DirectReadRequest()); return nil } catch { return error } }
        let signIn = Task { () async -> AgentUsageError? in do throws(AgentUsageError) { _ = try await self.readSignIn(generation: 0); return nil } catch { return error } }
        let said = await (read.value, signIn.value)
        await ending.value
        return said
    }
}

@Suite struct RulesTests {
    private struct Limit: Encodable { var percent: Double, mode = "display", now = start }
    private struct Full: Decodable { var rounded100: Bool }

    @Test func anOperationInTypesOfOnesOwn() throws {
        #expect(try UsageRules.eval("limit.full", Limit(percent: 100), as: Full.self).rounded100)
        func kind(_ op: String, _ input: some Encodable) -> AgentUsageError.Kind? { do { _ = try UsageRules.eval(op, input, as: Full.self); return nil } catch { return error.kind } }
        #expect(kind("no.such", Limit(percent: 1)) == .unknownOp && kind("limit.full", ["percent": 1]) == .badInput && kind("limit.full", Limit(percent: .nan)) == .badInput)
        #expect(kind("age.thresholds", ["pollMinutes": 5]) == .undecodable)
    }

    @Test func theReplies() throws {
        let usage = Data(#"{"five_hour":{"utilization":41,"resets_at":"2027-01-15T10:00:00Z"},"extra_usage":{"is_enabled":true,"used_credits":640,"monthly_limit":5000,"currency":"USD"}}"#.utf8)
        let u = try #require(try UsageRules.usage(usage, now: start, source: "endpoint"))
        #expect(u.fiveHour == 41 && u.fetchedAt == start && u.source == "endpoint")
        #expect(try UsageRules.usage(Data("<html>".utf8), now: start, source: "x") == nil && UsageRules.usage(Data([0xFF]), now: start, source: "x") == nil)
        let line = #"{"type":"control_response","response":{"subtype":"success","request_id":"u7","response":{"rate_limits":{"seven_day":{"utilization":8,"resets_at":"2027-01-20T00:00:00Z"}}}}}"#
        // (cut in the middle of a character after it)
        let a = try UsageRules.claudeCode(Data((line + "\n{\"x\":\"").utf8) + Data([0xD0]), request: "u7", now: start, source: "Claude Code")
        #expect(a.reading?.weekly == 8 && !a.saidNoLimits)
        #expect(try UsageRules.claudeCode(Data(#"{"type":"control_response","response":{"subtype":"success","request_id":"u7","response":{"rate_limits":null}}}"#.utf8), request: "u7", now: start, source: "x").saidNoLimits)
        let p = try #require(try UsageRules.profile(Data(#"{"account":{"uuid":"a","email":"ann@example.com"},"organization":{"uuid":"o","organization_type":"claude_pro"}}"#.utf8)))
        #expect(p.accountId == "a" && p.organizationId == "o" && p.plan?.verdict == .paid && p.accountKeys == ["email", "uuid"])
        #expect(try UsageRules.profile(Data("{}".utf8))?.accountId == nil && UsageRules.profile(Data("{}".utf8)) != nil)
        #expect(try UsageRules.profile(Data("nope".utf8)) == nil && UsageRules.claudeStatus(Data("nope".utf8), now: start) == nil)
        let s = try #require(try UsageRules.claudeStatus(Data(#"{"status":{"indicator":"none","description":"All Systems Operational"},"components":[]}"#.utf8), now: start))
        #expect(!s.isOutage && s.incident == nil)
    }

    @Test func whatWasPurchased() throws {
        let at = UTCInstant("2026-12-23T09:00:00Z")!, seat = SeatKey(rawValue: "anthropic/s-9de432187002a1d3")!, id = "purchase-example"
        func fact(_ field: SubscriptionFact.Field, _ value: SubscriptionValue, _ origin: SubscriptionOrigin = .operator) -> SubscriptionFact {
            SubscriptionFact(subscriptionId: id, field: field, value: value, origin: origin, effectiveFrom: "2026-12-23", zone: "America/Los_Angeles", recordedAt: at, revision: 1)
        }
        var r = SubscriptionRegister(subscription: .init(id: id, vendor: "anthropic", product: .claude, channel: "web"),
                                     grants: [SubscriptionGrant(id: "grant-example", subscriptionId: id, seatKey: seat, product: .claude, startsOn: "2026-12-01", end: .lastCoveredDay("2026-12-31"),
                                                                zone: "America/Los_Angeles", origin: .receipt, recordedAt: at)],
                                     facts: [fact(.renewal, .text("will_not_renew"))], asOf: UTCInstant("2026-12-23T09:03:00Z")!, purpose: .costProjection)
        let a = try UsageRules.resolve(r)
        #expect(a.subscriptionId == id && a.renewal == .willNotRenew && a.renewalOrigin == .operator && a.projectedCoverage == .covered && a.coveredUntilExclusive == UTCInstant("2027-01-01T08:00:00Z"))
        #expect(a.expectedNextRenewal == "none" && a.missingFields == [.payer, .price] && a.needsReview.isEmpty)
        // a price to the digit, and two explicit words that disagree
        r.facts += [fact(.price, .price(.amount(ExactDecimal("199.990")!, currency: "USD", interval: "month"))), fact(.payer, .text("personal")), fact(.payer, .text("sponsor"), .provider)]
        let b = try UsageRules.resolve(r)
        #expect(b.price == .amount(ExactDecimal("199.99")!, currency: "USD", interval: "month", quantity: 1) && b.needsReview.map(\.field) == ["payer"] && b.needsReview.first?.candidates.count == 2)
        #expect(try JSONDecoder().decode(SubscriptionRegister.self, from: JSONEncoder().encode(r)) == r)
        r.facts = [fact(.renewal, .text("whenever"))]
        #expect(throws: AgentUsageError.self) { try UsageRules.resolve(r) }
    }

    /// Only a true `notBilled` says so: a price beside a false one, or beside nothing, is a price.
    @Test func aPriceIsNotBilledOnlyWhenItSaysSo() throws {
        func price(_ json: String) throws -> SubscriptionPrice { try JSONDecoder().decode(SubscriptionPrice.self, from: Data(json.utf8)) }
        let paid = SubscriptionPrice.amount(ExactDecimal("20")!, currency: "USD", interval: "month")
        for flag in [#""notBilled":false,"#, #""notBilled":null,"#, ""] {
            let json = "{\(flag)\"amount\":\"20\",\"currency\":\"USD\",\"interval\":\"month\"}"
            #expect(try price(json) == paid, "\(json)")
            #expect(try JSONDecoder().decode(SubscriptionValue.self, from: Data(json.utf8)) == .price(paid), "\(json)")
        }
        #expect(try price(#"{"notBilled":true}"#) == .notBilled && price(String(decoding: JSONEncoder().encode(SubscriptionPrice.notBilled), as: UTF8.self)) == .notBilled)
        for bad in [#"{"notBilled":false}"#, #"{"notBilled":null}"#, #"{"notBilled":"yes"}"#, "{}"] { #expect(throws: DecodingError.self, "\(bad)") { try price(bad) } }
    }
}
