import Foundation
import Testing
import SafeNet

/// Everything an app uses can be named through the module. That this file compiles is the test: a type called SafeNet would hide the
/// module's name. (A plain import, so it also says that each is public.)
@Suite struct ModuleNameTests {
    @Test func theModulesNameLeadsToEverything() {
        let authenticated: SafeNet.AuthenticatedClient.Type = SafeNet.AuthenticatedClient.self
        let anonymous: SafeNet.PublicClient.Type = SafeNet.PublicClient.self
        let policy: SafeNet.RedirectPolicy = SafeNet.RedirectPolicy.sameOrigin
        let harden: ([String], URL?) -> [URL] = SafeNet.hardenProcessCaches(bundleIDs:in:)
        let purge: (URL?, [String]) -> [URL] = SafeNet.purgeLegacyURLCaches(in:bundleIDs:)
        let disable: () -> Void = SafeNet.disableSharedURLCache

        #expect(authenticated.defaultMaxBytes == anonymous.defaultMaxBytes && policy == .sameOrigin)
        #expect(SafeNet.legacyCacheFiles == ["Cache.db", "Cache.db-journal", "Cache.db-wal", "Cache.db-shm"])
        disable()
        #expect(harden([], nil).isEmpty && purge(nil, ["com.example.app"]).isEmpty)
        #expect(URLCache.shared.memoryCapacity == 0 && URLCache.shared.diskCapacity == 0)
    }
}
