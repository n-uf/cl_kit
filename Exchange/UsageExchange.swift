// AgentUsageExchange · the readings that this user's programs share, through agent-usage's v2 exchange: each writes what it
// measured under a folder of its own and reads the others', so all show the same numbers and a source is asked once for them.
//
// Nothing here takes a sign-in or reaches one, and nothing here could: the module knows only the calls of agent_usage.h, which has
// none that would. An app links it with agent-usage's minimal library, with the providers one (the same calls, and Codex and
// Antigravity beside Claude), or with the consumer one, which has these calls too.
//
// Every call reads files, waits for a lock or starts a program, so it runs on a serial queue of its own and is awaited. There are
// two: one for the files, one for asking a source, so a look never waits for a `claude` that takes its time.

import AppLifecycle
internal import CAgentUsageV2
import Foundation
import ProfileCore
import SafeFS

public actor UsageExchange {
    public struct Configuration: Sendable {
        /// This app's own folder, the only one written to. The library adds `readings/v2` to it, and to each peer's.
        public var owner: URL
        /// Other programs' folders, only read. One that isn't there has no readings, and is never made.
        public var peers: [URL]
        /// Optional discovery of peer store roots `<applicationSupport>/n-uf/<app-slug>`, looked for anew by each call.
        public var peerDiscovery: PeerStores.Discovery?
        /// The home folder whose Claude Code folders are looked at.
        public var home: String
        /// What the notices' name begins with. The apps share one; a check has its own ("test.<uuid>").
        public var notificationPrefix: String
        /// Nothing is written and no source is asked (pictures, a check of a screen).
        public var isReadOnly: Bool
        /// The gate all of the app's writers go through: once it closes, nothing is written here either.
        public var gate: LifecycleGate?
        /// The app's one reader of folders' records (ClaudeAuth's `FolderRecordReader`), or the exchange's own.
        public var records: any ClaudeCodeRecords
        public var clock: @Sendable () -> Date

        public init(owner: URL, peers: [URL] = [], peerDiscovery: PeerStores.Discovery? = nil, home: String = NSHomeDirectory(),
                    notificationPrefix: String, isReadOnly: Bool = false, gate: LifecycleGate? = nil,
                    records: any ClaudeCodeRecords = RecordedAccounts(), clock: @escaping @Sendable () -> Date = { Date() }) {
            self.owner = owner; self.peers = peers; self.peerDiscovery = peerDiscovery; self.home = home
            self.notificationPrefix = notificationPrefix; self.isReadOnly = isReadOnly; self.gate = gate
            self.records = records; self.clock = clock
        }

        /// Discovers peer store roots `<applicationSupport>/n-uf/<app-slug>` alongside any explicit legacy stores.
        public static func discoverPeers(applicationSupport: URL, ownSlug: String? = nil, legacyStores: [URL] = []) -> [URL] {
            PeerStores.discover(applicationSupport: applicationSupport, ownSlug: ownSlug, legacyStores: legacyStores)
        }

        /// Every peer folder this exchange reads: discovered stores (when `peerDiscovery` is set) plus explicit `peers`, deduplicated.
        public func resolvedPeers() -> [URL] {
            guard let peerDiscovery else { return peers }
            return PeerStores.discover(
                applicationSupport: peerDiscovery.applicationSupport,
                ownSlug: peerDiscovery.ownSlug,
                legacyStores: peers,
                excludingStore: owner
            )
        }

        /// Where agent-usage's own command keeps its readings: a peer for every app. nil: the system names no temporary folder.
        public static var commandFolder: URL? {
            (try? TempFolder.path()).map { URL(fileURLWithPath: $0, isDirectory: true).appendingPathComponent("n-uf-au/v2/cli", isDirectory: true) }
        }
    }

    /// Which records a look counts.
    public enum Scope: Sendable { case everyone, own, peers }

    public nonisolated let configuration: Configuration
    private nonisolated let notices: ChangeNotices
    /// This exchange's own calls, reads too: `close` waits for them.
    private let calls = LifecycleGate()
    private let files = BlockingIO("agent-usage.files"), asks = BlockingIO("agent-usage.asks")

    public init(_ configuration: Configuration) {
        self.configuration = configuration
        notices = ChangeNotices(prefix: configuration.notificationPrefix)
    }

    /// The library's version. Reads no file.
    public static var libraryVersion: String { au_version().map { String(cString: $0) } ?? "0" }

    // MARK: looking

    /// What is known of a seat now. Files only: nothing is asked and nothing is made.
    public func peek(_ seat: SeatKey, product: Product = .claude, maxAge: Duration = .seconds(300), scope: Scope = .everyone) async throws(AgentUsageError) -> UsageResult {
        notices.asked(seat)
        let configuration = configuration
        return try await call(files) {
            let request = Peek(now: configuration.clock(), seatKey: seat, product: product, maxAgeSecs: maxAge.seconds,
                               ownerRoot: scope == .peers ? nil : configuration.owner.path,
                               peerRoots: scope == .own ? [] : configuration.resolvedPeers().map(\.path))
            return try Wire.ask(au_v2_peek, request)
        }
    }

    /// The verified seats the other programs have readings of. Files only.
    public func peerSeats(maxAge: Duration = .seconds(300)) async throws(AgentUsageError) -> PeerSeats {
        let configuration = configuration
        return try await call(files) {
            let request = Peers(now: configuration.clock(), ownerRoot: configuration.owner.path,
                                peerRoots: configuration.resolvedPeers().map(\.path), maxAgeSecs: maxAge.seconds)
            return try Wire.ask(au_v2_list_peer_seats, request)
        }
    }

    /// The providers in the library this app is linked with.
    public func providers() async throws(AgentUsageError) -> [UsageProvider] {
        try await call(files) { try Wire.decode(Providers.self, Wire.take(au_providers())).providers }
    }

    /// What there is of those providers' products on this Mac, from files alone.
    public func discover() async throws(AgentUsageError) -> [UsageSourceFound] {
        let request = Home(home: configuration.home)
        return try await call(files) { try Wire.ask(au_discover, request, as: Found.self).sources }
    }

    /// The opaque key of a seat. It proves nothing about who sent a reading.
    public func seatKey(for subject: SeatSubject) async throws(AgentUsageError) -> SeatKey {
        try await call(files) { try Self.key(subject) }
    }
    private static func key(_ subject: SeatSubject) throws -> SeatKey { try Wire.ask(au_v2_seat_key, subject, as: Key.self).seatKey }

    /// The key of a product's profile on one machine, for a product whose account has no stable id: the one `seatKey(for: .local(…))`
    /// gives, and the same in every program. "default" is the product's usual folder in the user's own home; for another folder take
    /// the key `discover` or `refresh` has for it. `machineId` nil: this Mac's own. Never compare or export a key across machines.
    public func localSeatKey(vendor: String, product: Product, profile: String = "default", machineId: String? = nil) async throws(AgentUsageError) -> SeatKey {
        let request = LocalSeatKeyRequest(vendor: vendor, product: product, profile: profile, machineId: machineId)
        return try await call(files) { try Wire.ask(au_v2_local_seat_key, request, as: Key.self).seatKey }
    }

    /// The seat a Claude Code folder's own record names now, or why it names none.
    public func seat(of folder: ClaudeCodeFolder) async throws(AgentUsageError) -> FolderSeat {
        try await call(files) { try Self.seat(folder) }
    }
    private static func seat(_ folder: ClaudeCodeFolder) throws -> FolderSeat { try Wire.ask(au_claude_folder_identity, FolderRequest(folder)) }

    // MARK: whose it is

    /// The folder's account now: right before a program starts on it.
    public func bracket(_ folder: ClaudeCodeFolder) async throws(AgentUsageError) -> AccountBracket {
        let records = configuration.records
        return try await call(files) { AccountBracket(opening: folder, records: records) }
    }

    /// Whether what the program answered is its folder's account's: asked after it answered. `word`: what it said of itself;
    /// `others`: the other Claude Code folders on this Mac (the same folder among them doesn't count).
    public func verify(_ bracket: AccountBracket, said word: ClaudeCodeAccount?, others: [ClaudeCodeFolder]) async throws(AgentUsageError) -> BracketVerdict {
        let records = configuration.records
        return try await call(files) {
            func real(_ f: ClaudeCodeFolder) -> String { URL(fileURLWithPath: f.recordPath).resolvingSymlinksInPath().path }
            let own = real(bracket.folder), theirs = others.filter { real($0) != own }.compactMap { records.account(of: $0) }
            do {
                let ids = try bracket.verify(word: word, after: records.account(of: bracket.folder), others: theirs)
                let seat = try Self.key(.account(vendor: "anthropic", id: ids.account, organization: ids.organization))
                // (the library reads the same record its own way: both must name the seat)
                guard try Self.seat(bracket.folder).seatKey == seat else { return .refused(.switched) }
                return .proven(SeatProof(seat: seat, basis: .bracket(bracket.folder)))
            } catch let r as AccountBracket.Refusal { return .refused(r) }
        }
    }

    /// The folder's word alone, for a record that only says that asking gave nothing. nil: the folder names no seat.
    public func folderProof(_ folder: ClaudeCodeFolder) async throws(AgentUsageError) -> SeatProof? {
        try await seat(of: folder).seatKey.map { SeatProof(seat: $0, basis: .folder(folder)) }
    }

    // MARK: writing

    /// Writes a measurement this app already has under its own folder, and tells the other programs. No source is asked.
    public func publish(_ record: UsageRecord, verifiedBy proof: SeatProof) async throws(AgentUsageError) -> PublishOutcome {
        if configuration.isReadOnly { return .refused(.readOnly) }
        guard proof.seat == record.seatKey else { return .refused(.anotherSeat) }
        guard proof.coversNumbers || !record.hasNumbers else { return .refused(.notProven) }
        let request = Observe(now: configuration.clock(), ownerRoot: configuration.owner.path, record: record, identity: Identity(proof)), notices = notices
        return try await call(files, writes: true) {
            let done = try Wire.ask(au_v2_observe, request, as: Observed.self)
            if done.published { notices.post(record.seatKey) }
            return done.published ? .published : .refused(done.reason ?? .storeUnavailable)
        }
    }

    /// Asks one source, once among all of this user's programs that want the seat: whoever asks holds the seat's lock, the others
    /// wait and take what it found. The library checks whose the answer is by the same three looks as `AccountBracket`, writes it under
    /// this app's folder and says so (`published`). At most `wait` and then `timeout`; `close` is heard while it waits, but not a
    /// program already asked, which ends by its own time limit. Read-only, no source is asked: the answer (`noSource`) is what is known of
    /// the request's seat, or of the one its Claude Code folder names; without either, nothing.
    public func refresh(_ request: RefreshRequest) async throws(AgentUsageError) -> UsageResult {
        if let seat = request.seat { notices.asked(seat) }
        let configuration = configuration, notices = notices, asks = asks
        let end = ContinuousClock.now + request.wait
        return try await gated(writes: !configuration.isReadOnly) {
            while true {
                let left = max(.zero, ContinuousClock.now.duration(to: end))
                let slice = min(left, .seconds(1))
                let r = try await asks.run {
                    var wire = Refresh(request, configuration, wait: slice)
                    if wire.source == nil, wire.seatKey == nil {
                        if case .claudeCode(_, let folder) = request.source { wire.seatKey = try Self.seat(folder).seatKey }
                        if wire.seatKey == nil { return try Self.nothing(of: request.product, at: wire.now) }
                    }
                    let r = try Wire.ask(au_v2_refresh, wire, as: UsageResult.self)
                    if r.published == true, let seat = r.seatKey { notices.post(seat) }
                    return r
                }
                guard r.refresh == .inProgress, ContinuousClock.now < end else { return r }
                try Task.checkCancellation()
            }
        }
    }

    /// The answer of a refresh that has no source and knows no seat to look up.
    private static func nothing(of product: Product, at now: Date) throws(AgentUsageError) -> UsageResult {
        guard let asOf = UTCInstant(now) else { throw AgentUsageError(.badInput, "\"now\" is no moment") }
        return UsageResult(resultVersion: 1, seatKey: nil, product: product, asOf: asOf, snapshot: nil, checks: [], refresh: .noSource)
    }

    // MARK: locks

    /// The file a refresh of a seat holds a lock on while it asks, and the folder it is in (made when it isn't there).
    public func lockPath(of seat: SeatKey, product: Product = .claude, quotaDomain: String? = nil) async throws(AgentUsageError) -> LockPath {
        let request = LockRequest(seatKey: seat, product: product, quotaDomain: quotaDomain)
        return try await call(files, writes: true) { try Wire.ask(au_v2_lock_path, request) }
    }

    /// Keeps every program of this user from asking about a seat until the lock is let go. nil: one is asking now. Hold it no longer
    /// than needed, and never across a `refresh` of the same seat, which would wait for it.
    public func holdRefreshes(of seat: SeatKey, product: Product = .claude, quotaDomain: String? = nil) async throws(AgentUsageError) -> SeatLock? {
        let request = LockRequest(seatKey: seat, product: product, quotaDomain: quotaDomain)
        return try await call(files, writes: true) { try SeatLock.take(Wire.ask(au_v2_lock_path, request, as: LockPath.self).path) }
    }

    /// Where `ClaudeSignIn` takes its folders' locks (its `locks:`), so that sign-ins and refreshes lock in one place that every program
    /// of this user finds, whatever its $TMPDIR and $HOME say: the library's own lock folder, checked to be in the temporary folder
    /// SafeFS names.
    public func signInLocks() async throws(AgentUsageError) -> URL {
        // (the folder is the same for every seat)
        let request = NamedLockRequest()
        return try await call(files, writes: true) {
            let folder = try Wire.ask(au_v2_lock_path, request, as: LockPath.self).directory
            guard let temporary = try? TempFolder.path(), folder.hasPrefix(temporary + "/") else {
                throw AgentUsageError(.internal, "the library and the system name different temporary folders")
            }
            return URL(fileURLWithPath: folder, isDirectory: true)
        }
    }

    // MARK: hearing, and ending

    /// The seats some program wrote a new record of, this one included. Each stream hears everything from when it is asked for.
    public nonisolated var changes: AsyncStream<SeatKey> { notices.stream() }

    /// Ends for good, in this order: no call begins any more (`closed`), those waiting are dropped, those under way end and tell what
    /// they wrote, then the streams end. Once it returns nothing here writes a file or starts a program. An app that removes its data
    /// closes this before, or drains the gate it gave.
    public func close() async {
        await calls.drain()
        notices.close()
    }

    // MARK: the calls

    private func call<T: Sendable>(_ queue: BlockingIO, writes: Bool = false, _ work: @escaping @Sendable () throws -> T) async throws(AgentUsageError) -> T {
        try await gated(writes: writes) { try await queue.run(work) }
    }

    /// Counted by this exchange's gate, and a write by the app's too.
    private func gated<T: Sendable>(writes: Bool, _ body: @escaping @Sendable () async throws -> T) async throws(AgentUsageError) -> T {
        let app = writes ? configuration.gate : nil
        do {
            return try await calls.write { if let app { try await app.write(body) } else { try await body() } }
        } catch { throw AgentUsageError(error) }
    }

    /// The proof that a provider's own reply gives: it named the account and the organisation the reading is of.
    package func proof(account: String, organization: String) async throws(AgentUsageError) -> SeatProof {
        SeatProof(provider: try await seatKey(for: .account(vendor: "anthropic", id: account, organization: organization)))
    }
}
