import Foundation
import ProfileCore
import SafeFS
import Testing
@testable import AgentUsageExchange

@Suite struct PeerStoresTests {
    /// Makes each folder of `below` that isn't there, 0700 whatever the umask is, and gives the real path of the whole.
    @discardableResult
    private func folders(_ home: Home, _ below: String) throws -> URL {
        var path = home.path
        for part in below.split(separator: "/") {
            path += "/" + part
            if mkdir(path, 0o700) == 0 { try #require(chmod(path, 0o700) == 0) } else { try #require(errno == EEXIST) }
        }
        let resolved = try #require(realpath(path, nil))
        defer { free(resolved) }
        return URL(fileURLWithPath: String(cString: resolved), isDirectory: true)
    }

    /// A program's store with nothing in it yet: its root `n-uf/<slug>`, which is its exchange's `owner` and what a peer sees.
    private func makeStore(_ home: Home, slug: String) throws -> URL {
        try folders(home, "AppSupport/n-uf/" + slug + "/readings/v2")
        return try folders(home, "AppSupport/n-uf/" + slug)
    }

    private func exchange(_ home: Home, owner: URL, discovery: PeerStores.Discovery? = nil) -> UsageExchange {
        UsageExchange(.init(owner: owner, peerDiscovery: discovery, home: home.path, notificationPrefix: "test.\(UUID().uuidString)", clock: { noon }))
    }

    private func proven(_ e: UsageExchange, _ home: Home, _ p: Person, _ name: String) async throws -> SeatProof {
        let folder = try home.sign(name, p), bracket = try await e.bracket(folder)
        guard case .proven(let proof) = try await e.verify(bracket, said: p.word, others: [folder]) else {
            throw AgentUsageError(.internal, "not proven")
        }
        return proof
    }

    /// Where the library files a Claude seat's record, below a store's root.
    private func filed(_ seat: SeatKey) -> String { "readings/v2/claude/" + seat.rawValue + ".json" }

    @Test func discoversPeersAndMatchesConfigurationHelper() throws {
        let home = try Home(), appSupport = home.root("AppSupport"), legacy = home.root("legacy-peer")
        let alpha = try makeStore(home, slug: "alpha"), beta = try makeStore(home, slug: "beta")

        #expect(PeerStores.isValidSlug("alpha") && !PeerStores.isValidSlug(".alpha") && !PeerStores.isValidSlug("../alpha"))
        let direct = PeerStores.discover(applicationSupport: appSupport, ownSlug: "alpha", legacyStores: [legacy])
        let viaConfig = UsageExchange.Configuration.discoverPeers(applicationSupport: appSupport, ownSlug: "alpha", legacyStores: [legacy])
        #expect(direct == viaConfig)
        #expect(direct == [beta, legacy])
        // a store's root, and one that is listed too is there once
        #expect(beta.path.hasSuffix("/AppSupport/n-uf/beta"))
        #expect(PeerStores.discover(applicationSupport: appSupport, legacyStores: [home.root("AppSupport/n-uf/beta"), legacy, alpha]) == [alpha, beta, legacy])
    }

    @Test func configurationResolvedPeersPreservesBackwardsCompatibility() throws {
        let home = try Home(), appSupport = home.root("AppSupport"), legacy = home.root("legacy")
        let alpha = try makeStore(home, slug: "alpha"), beta = try makeStore(home, slug: "beta")

        // Existing initializer call without peerDiscovery stays 100% source-compatible and returns explicit peers only.
        let staticConfig = UsageExchange.Configuration(owner: alpha, peers: [legacy], home: home.path, notificationPrefix: "test.static") { noon }
        #expect(staticConfig.peerDiscovery == nil)
        #expect(staticConfig.resolvedPeers() == [legacy])

        // With peerDiscovery, the stores under n-uf/ come first, an explicit peer among them is there once, and the exchange's own
        // store is left out: by its slug, and by its folder when no slug is given (then also as an explicit peer).
        for (slug, peers) in [("alpha", [legacy, beta]), (nil, [legacy, beta]), (nil, [alpha, home.root("AppSupport/n-uf/beta"), legacy])] as [(String?, [URL])] {
            let config = UsageExchange.Configuration(owner: alpha, peers: peers, peerDiscovery: .init(applicationSupport: appSupport, ownSlug: slug),
                                                     home: home.path, notificationPrefix: "test.dynamic", clock: { noon })
            #expect(config.resolvedPeers() == [beta, legacy], "\(slug ?? "no slug"), \(peers.count) peers")
        }
    }

    @Test func exchangeDynamicallyDiscoversPeerStoresAndIgnoresSymlinks() async throws {
        let home = try Home(), appSupport = home.root("AppSupport")
        let alphaRoot = try makeStore(home, slug: "alpha"), betaRoot = try makeStore(home, slug: "beta")
        // Symlinked peer store that must be ignored by discovery.
        let rogueRoot = try folders(home, "rogue-target")
        #expect(symlink(rogueRoot.path, appSupport.path + "/n-uf/rogue") == 0)

        // no slug: its owner alone keeps alpha's own store out of its peers
        let alpha = exchange(home, owner: alphaRoot, discovery: .init(applicationSupport: appSupport))
        let beta = exchange(home, owner: betaRoot), rogue = exchange(home, owner: rogueRoot)

        let proofAlpha = try await proven(alpha, home, Person(), "alpha")
        let proofBeta = try await proven(beta, home, Person(), "beta"), proofRogue = try await proven(rogue, home, Person(), "rogue")
        #expect(try await alpha.publish(#require(.claude(proofAlpha.seat, meters: meters, at: noon - 120)), verifiedBy: proofAlpha) == .published)
        #expect(try await beta.publish(#require(.claude(proofBeta.seat, meters: meters, at: noon - 120)), verifiedBy: proofBeta) == .published)
        #expect(try await rogue.publish(#require(.claude(proofRogue.seat, meters: meters, at: noon - 120)), verifiedBy: proofRogue) == .published)

        // Each record is at `<root>/readings/v2/claude/anthropic/`, the one place peers look in, and nowhere else.
        #expect(filed(proofBeta.seat).hasPrefix("readings/v2/claude/anthropic/"))
        #expect(home.files("AppSupport/n-uf/alpha") == [filed(proofAlpha.seat)])
        #expect(home.files("AppSupport/n-uf/beta") == [filed(proofBeta.seat)])
        #expect(home.files("rogue-target") == [filed(proofRogue.seat)])

        // alpha sees beta via zero-edit discovery, and never reads symlinked rogue, nor itself as a peer.
        #expect(try await alpha.peek(proofBeta.seat).window(UsageWindow.weekly)?.window.used?.text == "62")
        #expect(try await alpha.peek(proofRogue.seat).snapshot == nil)
        #expect(try await alpha.peerSeats().seats.map(\.seatKey) == [proofBeta.seat])

        // A brand-new peer gamma appears AFTER alpha was created: alpha discovers it dynamically on next peek/peerSeats. The library
        // makes gamma's `readings/v2` as it publishes: what it makes is what discovery takes.
        let gamma = exchange(home, owner: try folders(home, "AppSupport/n-uf/gamma"))
        let proofGamma = try await proven(gamma, home, Person(), "gamma")
        #expect(alpha.configuration.resolvedPeers() == [betaRoot])
        #expect(try await gamma.publish(#require(.claude(proofGamma.seat, meters: meters, at: noon - 60)), verifiedBy: proofGamma) == .published)
        #expect(home.files("AppSupport/n-uf/gamma") == [filed(proofGamma.seat)])

        #expect(try await alpha.peek(proofGamma.seat).window(UsageWindow.fiveHour)?.window.used?.text == "100")
        #expect(Set(try await alpha.peerSeats().seats.map(\.seatKey)) == Set([proofBeta.seat, proofGamma.seat]))

        for e in [alpha, beta, gamma, rogue] { await e.close() }
    }
}
