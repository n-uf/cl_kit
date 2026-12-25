import Foundation
import ProfileCore
import SafeFS
import Testing
@testable import AgentUsageExchange

@Suite struct PeerStoresTests {
    private func makeStore(_ home: Home, appSupport: String, slug: String) throws -> URL {
        let path = appSupport + "/n-uf/" + slug + "/readings/v2"
        try FileManager.default.createDirectory(atPath: path, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let resolved = try #require(realpath(path, nil))
        defer { free(resolved) }
        return URL(fileURLWithPath: String(cString: resolved), isDirectory: true)
    }

    private func proven(_ e: UsageExchange, _ home: Home, _ p: Person, _ name: String) async throws -> SeatProof {
        let folder = try home.sign(name, p), bracket = try await e.bracket(folder)
        guard case .proven(let proof) = try await e.verify(bracket, said: p.word, others: [folder]) else {
            throw AgentUsageError(.internal, "not proven")
        }
        return proof
    }

    @Test func discoversPeersAndMatchesConfigurationHelper() throws {
        let home = try Home()
        let appSupportPath = home.path + "/AppSupport"
        let appSupport = URL(fileURLWithPath: appSupportPath, isDirectory: true)
        let alpha = try makeStore(home, appSupport: appSupportPath, slug: "alpha")
        let beta = try makeStore(home, appSupport: appSupportPath, slug: "beta")
        let legacy = home.root("legacy-peer")

        #expect(PeerStores.isValidSlug("alpha") && !PeerStores.isValidSlug(".alpha") && !PeerStores.isValidSlug("../alpha"))
        let direct = PeerStores.discover(applicationSupport: appSupport, ownSlug: "alpha", legacyStores: [legacy])
        let viaConfig = UsageExchange.Configuration.discoverPeers(applicationSupport: appSupport, ownSlug: "alpha", legacyStores: [legacy])
        #expect(direct == viaConfig)
        #expect(direct == [beta, legacy])
        #expect(!direct.contains(alpha))
    }

    @Test func configurationResolvedPeersPreservesBackwardsCompatibility() throws {
        let home = try Home()
        let appSupportPath = home.path + "/AppSupport"
        let appSupport = URL(fileURLWithPath: appSupportPath, isDirectory: true)
        let alpha = try makeStore(home, appSupport: appSupportPath, slug: "alpha")
        let beta = try makeStore(home, appSupport: appSupportPath, slug: "beta")
        let legacy = home.root("legacy")

        // Existing initializer call without peerDiscovery stays 100% source-compatible and returns explicit peers only.
        let staticConfig = UsageExchange.Configuration(owner: alpha, peers: [legacy], home: home.path, notificationPrefix: "test.static") { noon }
        #expect(staticConfig.peerDiscovery == nil)
        #expect(staticConfig.resolvedPeers() == [legacy])

        // With peerDiscovery enabled, resolves peers under n-uf/ alongside legacy peers and excludes own store.
        let dynamicConfig = UsageExchange.Configuration(
            owner: alpha,
            peers: [legacy, beta],
            peerDiscovery: .init(applicationSupport: appSupport, ownSlug: "alpha"),
            home: home.path,
            notificationPrefix: "test.dynamic",
            clock: { noon }
        )
        #expect(dynamicConfig.resolvedPeers() == [beta, legacy])
    }

    @Test func exchangeDynamicallyDiscoversPeerStoresAndIgnoresSymlinks() async throws {
        let home = try Home()
        let appSupportPath = home.path + "/AppSupport"
        let appSupport = URL(fileURLWithPath: appSupportPath, isDirectory: true)
        let alphaRoot = try makeStore(home, appSupport: appSupportPath, slug: "alpha")
        let betaRoot = try makeStore(home, appSupport: appSupportPath, slug: "beta")

        // Symlinked peer store that must be ignored by discovery.
        let rogueTarget = home.root("rogue-target")
        try FileManager.default.createDirectory(atPath: rogueTarget.path + "/readings/v2", withIntermediateDirectories: true)
        #expect(symlink(rogueTarget.path, appSupportPath + "/n-uf/rogue") == 0)

        let alpha = UsageExchange(.init(
            owner: alphaRoot,
            peerDiscovery: .init(applicationSupport: appSupport, ownSlug: "alpha"),
            home: home.path,
            notificationPrefix: "test.\(UUID().uuidString)",
            clock: { noon }
        ))
        let beta = UsageExchange(.init(
            owner: betaRoot,
            home: home.path,
            notificationPrefix: "test.\(UUID().uuidString)",
            clock: { noon }
        ))
        let rogue = UsageExchange(.init(
            owner: rogueTarget.appendingPathComponent("readings/v2", isDirectory: true),
            home: home.path,
            notificationPrefix: "test.\(UUID().uuidString)",
            clock: { noon }
        ))

        let pBeta = Person(), pRogue = Person()
        let proofBeta = try await proven(beta, home, pBeta, "beta")
        let proofRogue = try await proven(rogue, home, pRogue, "rogue")
        #expect(try await beta.publish(#require(.claude(proofBeta.seat, meters: meters, at: noon - 120)), verifiedBy: proofBeta) == .published)
        #expect(try await rogue.publish(#require(.claude(proofRogue.seat, meters: meters, at: noon - 120)), verifiedBy: proofRogue) == .published)

        // alpha sees beta via zero-edit discovery, and never reads symlinked rogue.
        let peekBeta = try await alpha.peek(proofBeta.seat)
        #expect(peekBeta.window(UsageWindow.weekly)?.window.used?.text == "62")
        #expect(try await alpha.peek(proofRogue.seat).snapshot == nil)
        #expect(try await alpha.peerSeats().seats.map(\.seatKey) == [proofBeta.seat])

        // A brand-new peer gamma appears AFTER alpha was created: alpha discovers it dynamically on next peek/peerSeats.
        let gammaRoot = try makeStore(home, appSupport: appSupportPath, slug: "gamma")
        let gamma = UsageExchange(.init(
            owner: gammaRoot,
            home: home.path,
            notificationPrefix: "test.\(UUID().uuidString)",
            clock: { noon }
        ))
        let pGamma = Person()
        let proofGamma = try await proven(gamma, home, pGamma, "gamma")
        #expect(try await gamma.publish(#require(.claude(proofGamma.seat, meters: meters, at: noon - 60)), verifiedBy: proofGamma) == .published)

        #expect(try await alpha.peek(proofGamma.seat).window(UsageWindow.fiveHour)?.window.used?.text == "100")
        #expect(Set(try await alpha.peerSeats().seats.map(\.seatKey)) == Set([proofBeta.seat, proofGamma.seat]))

        await alpha.close()
        await beta.close()
        await gamma.close()
        await rogue.close()
    }
}
