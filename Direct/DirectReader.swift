// AgentUsageDirect · one profile's reader: the library's state machine that decides when to read and whose the numbers are, the
// credential it reads with, and the reads themselves.
//
// The reader decides, the app performs. The app tells it what happened (`tick`, `handle`) and does the actions of each step in
// their order. Two of them need the credential, and those the actor does: `readSignIn` and `fetchUsage`. So the token goes from the
// app's CredentialSource into this actor and from there into a request, and nothing else of the app holds it.
//
// The state machine is worked out in memory, in the actor, so events are taken one at a time and in order. What blocks (the app's
// store, a read, the saved file) runs on a serial queue of the reader's own.

import AgentUsageExchange
import AppLifecycle
import ClaudeAuth
import Foundation
import ProfileCore

public actor DirectReader {
    public struct Configuration: Sendable {
        /// The profile's folder.
        public var folder: AuthFolder
        /// The account the profile is linked to; nil: none.
        public var linked: Seat?
        /// When the first read of a new reader is due; nil: at once.
        public var firstFetch: Date?
        public var timing: ReaderTiming
        /// Where it is saved between runs; nil: nowhere, so each start is a new reader.
        public var snapshot: SnapshotFile?
        /// How requests name the app.
        public var userAgent: String?

        public init(folder: AuthFolder, linked: Seat? = nil, firstFetch: Date? = nil, timing: ReaderTiming = ReaderTiming(), snapshot: SnapshotFile? = nil,
                    userAgent: String? = nil) {
            self.folder = folder; self.linked = linked; self.firstFetch = firstFetch; self.timing = timing; self.snapshot = snapshot; self.userAgent = userAgent
        }
    }

    /// How it started.
    public enum Start: Equatable, Sendable {
        /// Nothing was saved.
        case new
        /// From what was saved. A read that was under way then is made again.
        case resumed
        /// What was saved couldn't be used, and why: a new reader, and the refused file put aside.
        case healed(AgentUsageError)
    }

    public nonisolated let configuration: Configuration
    public nonisolated let start: Start
    private let exchange: UsageExchange
    private let credentials: any CredentialSource, http: any HTTPTransport
    private let reader: ReaderHandle
    private let blocking = BlockingIO("agent-usage.direct"), calls = LifecycleGate()
    /// The sign-in the reader said to keep.
    private var kept: DirectCredential?
    /// Set once, by the first `close`.
    private var closing: Task<Void, Never>?

    /// Starts a profile's reader: from what was saved, else a new one. A saved reader that can't be used is never an error, only a
    /// `start` that says so; the errors are those of a new one (`badInput`: timing the library doesn't take).
    public static func open(_ configuration: Configuration, exchange: UsageExchange, credentials: any CredentialSource, http: any HTTPTransport) async throws(AgentUsageError) -> DirectReader {
        let clock = exchange.configuration.clock, blocking = BlockingIO("agent-usage.direct.start")
        do {
            let (reader, start) = try await blocking.run { () throws -> (ReaderHandle, Start) in
                var trouble: AgentUsageError?
                if let file = configuration.snapshot {
                    let saved = file.load()
                    trouble = saved.why
                    if let text = saved.text {
                        do throws(AgentUsageError) { return (try ReaderHandle(resuming: text), .resumed) } catch { file.putAside(Data(text.utf8), error.words); trouble = error }
                    }
                }
                let new = try ReaderHandle(firstFetch: configuration.firstFetch ?? clock(), linked: configuration.linked.map(SeatWire.init), timing: configuration.timing)
                return (new, trouble.map(Start.healed) ?? .new)
            }
            return DirectReader(configuration, reader, start, exchange, credentials, http)
        } catch { throw AgentUsageError(error) }
    }

    private init(_ configuration: Configuration, _ reader: ReaderHandle, _ start: Start, _ exchange: UsageExchange, _ credentials: any CredentialSource, _ http: any HTTPTransport) {
        self.configuration = configuration; self.reader = reader; self.start = start; self.exchange = exchange; self.credentials = credentials; self.http = http
    }

    // MARK: the state machine

    /// The periodic event.
    public func tick(statusLine: DirectReading? = nil, folderThere: Bool = true) throws(AgentUsageError) -> ReaderStep {
        try handle(.tick(now: now, statusLine: statusLine, folderThere: folderThere))
    }

    /// One event in; what to do about it, in order. An event the library refuses changes nothing: if it was the answer to a read,
    /// tell the reader that the read failed, or it goes on waiting for it.
    public func handle(_ event: ReaderEvent) throws(AgentUsageError) -> ReaderStep { try apply(event, offering: nil) }

    /// `offering`: the credential the event is about, kept if the reader says so. nil: that look found none, and "keep" is said of
    /// that too, so the one from an earlier look goes.
    private func apply(_ event: ReaderEvent, offering: DirectCredential?) throws(AgentUsageError) -> ReaderStep {
        if closing != nil { throw AgentUsageError(.closed, "closed") }
        var step = try reader.handle(event)
        for a in step.actions {
            if a == .keepSignIn { kept = offering }
            if a == .forgetSignIn { kept = nil }
        }
        step.actions.removeAll { $0 == .keepSignIn || $0 == .forgetSignIn }
        return step
    }

    /// What to show of it at `date` (now, when not given).
    public func view(at date: Date? = nil) throws(AgentUsageError) -> ReaderView { try reader.view(at: date ?? now) }

    /// The whole state as text, for `SnapshotFile`. No token is in it; addresses are.
    public func snapshot() throws(AgentUsageError) -> String { try reader.snapshot() }

    /// An operation of the library on this reader as it is (agent-usage's docs/model.md, "reader.…"), with the rest of its input.
    public func ask<Answer: Decodable>(_ operation: String, _ input: some Encodable, as type: Answer.Type = Answer.self) throws(AgentUsageError) -> Answer {
        // (the reader's text goes in as it is: read and written again it could lose a digit)
        let rest = try Wire.text(input)
        guard rest.hasPrefix("{") else { throw AgentUsageError(.badInput, "the input isn't an object") }
        return try UsageRules.eval(operation, text: "{\"reader\":" + (try reader.snapshot()) + (rest == "{}" ? "" : ",") + rest.dropFirst(), as: type)
    }

    /// An automatic renewal may run now. `folderNow`: the account the folder's record names now.
    public func mayRenewByItself(autoRenew: Bool, folderNow: Seat?, lastAttempt: Date?) throws(AgentUsageError) -> Bool {
        struct Input: Encodable { var autoRenew: Bool, folder: SeatWire?, lastAttempt: Date?, now: Date }
        struct Answer: Decodable { var mayRenewByItself: Bool }
        return try ask("reader.may_renew_by_itself", Input(autoRenew: autoRenew, folder: folderNow.map(SeatWire.init), lastAttempt: lastAttempt, now: now), as: Answer.self).mayRenewByItself
    }
    /// A renewal may run in the folder as it is: never another account's sign-in renewed in this profile's name.
    public func renews(in folderNow: Seat?) throws(AgentUsageError) -> Bool {
        struct Input: Encodable { var folder: SeatWire? }
        struct Answer: Decodable { var renewsIn: Bool }
        return try ask("reader.renews_in", Input(folder: folderNow.map(SeatWire.init)), as: Answer.self).renewsIn
    }

    // MARK: with the credential

    /// Does `.readSignIn`: the app's source is asked, the reader is told, and the credential is kept or not as it says.
    public func readSignIn(generation: Int) async throws(AgentUsageError) -> ReaderStep {
        let credentials = credentials, folder = configuration.folder
        let signIn = try await run { credentials.credential(for: folder) }
        var credential: DirectCredential?
        if case .signedIn(let c) = signIn { credential = c }
        return try apply(.signInRead(KeptSignIn(signIn), generation: generation, now: now), offering: credential)
    }

    /// Does `.fetchUsage`: one read with the kept credential, and the reader told what came of it. `profile`: the account and the plan
    /// are looked up too, for a `.lookUp` or `.lookUpPlan` of the same step, which the app answers from the result.
    public func fetchUsage(_ request: ReaderRequest, profile: Bool = false) async throws(AgentUsageError) -> (result: DirectReadResult?, step: ReaderStep) {
        // (the sign-in may have been let go since the reader asked: then there is nothing to ask with)
        guard let kept, kept.keyHash8 == request.key else { return (nil, try handle(.usageFailed(.signInGone, request, now: now))) }
        let wanted = DirectReadRequest(source: configuration.timing.endpointSource, profile: profile)
        let r: DirectReadResult
        do { r = try await read(wanted, with: { .signedIn(kept) }) } catch {
            // the reader waits for an answer: it gets one, unless there is no more reading at all
            if error.kind == .closed { throw error }
            return (nil, try handle(.usageFailed(.network(error.kind.rawValue), request, now: now)))
        }
        return (r, try handle(r.outcome == .ok ? .usageAnswer(r.usage, request, now: r.now) : .usageFailed(r.failure ?? .signInGone, request, now: r.now)))
    }

    /// One direct read, apart from the state machine: with the kept credential, else with what the app's source has.
    public func read(_ request: DirectReadRequest) async throws(AgentUsageError) -> DirectReadResult {
        let kept = kept, credentials = credentials, folder = configuration.folder
        return try await read(request, with: { kept.map(DirectSignIn.signedIn) ?? credentials.credential(for: folder) })
    }

    private func read(_ request: DirectReadRequest, with credential: @escaping @Sendable () -> DirectSignIn) async throws(AgentUsageError) -> DirectReadResult {
        let host = Host(credential: credential, transport: http), clock = exchange.configuration.clock, agent = configuration.userAgent
        return try await run(onCancel: { host.cancel() }) {
            var request = request
            request.now = request.now ?? clock()
            request.userAgent = request.userAgent ?? agent
            return try host.read(request)
        }
    }

    // MARK: whose it is

    /// The proof to publish a read's numbers with: the provider's reply named the token's account. nil: it named none (a read with
    /// `profile: true` asks).
    public func proof(of result: DirectReadResult) async throws(AgentUsageError) -> SeatProof? {
        guard let account = result.profile?.accountId, let organization = result.profile?.organizationId else { return nil }
        return try await exchange.proof(account: account, organization: organization)
    }

    /// The proof to publish the numbers the reader keeps with: the account lookup named the account of the sign-in they were read
    /// with. nil: there are none, or whose they are isn't confirmed.
    public func proofOfNumbers() async throws(AgentUsageError) -> SeatProof? {
        let v = try view()
        guard v.usage != nil, !v.unconfirmed, let account = v.numbersAccount, let organization = v.numbersOrganization else { return nil }
        return try await exchange.proof(account: account, organization: organization)
    }

    // MARK: saving, and ending

    /// Saves the reader for the next start (the `.save` action, beside the app's own record). Nothing without a `snapshot` file.
    public func save() async throws(AgentUsageError) {
        if closing != nil { throw AgentUsageError(.closed, "closed") }
        guard let file = configuration.snapshot else { return }
        let text = try reader.snapshot(), writer = writer(file, text)
        do { try await calls.write(writer) } catch { throw AgentUsageError(error) }
    }

    /// The saved file's one writer: off Swift's threads and through the app's gate, when it gave one.
    private func writer(_ file: SnapshotFile, _ text: String) -> @Sendable () async throws -> Void {
        let app = exchange.configuration.gate, blocking = blocking, isReadOnly = exchange.configuration.isReadOnly
        let write: @Sendable () async throws -> Void = { try await blocking.run { try file.save(text) } }
        return { if isReadOnly { return }; if let app { try await app.write(write) } else { try await write() } }
    }

    /// Ends for good, in this order: no call begins any more, a request under way is cancelled and its read ends, the credential is let
    /// go, and the reader is saved a last time (`saving: false` when its profile is gone; nothing is written once the app's gate has
    /// closed). Close it before the exchange.
    public func close(saving: Bool = true) async {
        let last = saving ? try? reader.snapshot() : nil
        let ending = closing ?? Task {
            await calls.drain()
            self.kept = nil
            if let file = self.configuration.snapshot, let last { try? await self.writer(file, last)() }
        }
        closing = ending
        await ending.value
    }

    private var now: Date { exchange.configuration.clock() }

    /// Off Swift's threads, and counted by this reader's gate.
    private func run<T: Sendable>(onCancel: @escaping @Sendable () -> Void = {}, _ work: @escaping @Sendable () throws -> T) async throws(AgentUsageError) -> T {
        // (the gate itself closes a moment after `close` was asked for)
        if closing != nil { throw AgentUsageError(.closed, "closed") }
        let blocking = blocking
        do {
            return try await calls.write { try await withTaskCancellationHandler { try await blocking.run(work) } onCancel: { onCancel() } }
        } catch { throw AgentUsageError(error) }
    }
}
