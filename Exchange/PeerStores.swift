// AgentUsageExchange · zero-edit peer-store discovery: validates `<applicationSupport>/n-uf/<app-slug>/readings/v2/` and gives the store
// root, `<applicationSupport>/n-uf/<app-slug>`, alongside any explicit legacy stores. An `owner` and a peer are store roots: agent-usage
// adds `readings/v2` itself. Symlink, UID, write-permission, slug, cap and realpath-deduplication invariants are SafeFS's.

import Foundation
import SafeFS

public enum PeerStores {
    /// Maximum number of peer slugs discovered under `<applicationSupport>/n-uf/`.
    public static let maxDiscovered = PeerFolders.maxDiscovered

    /// Configuration for discovering peer store roots `<applicationSupport>/n-uf/<app-slug>`.
    public struct Discovery: Equatable, Sendable {
        /// Base Application Support directory containing `n-uf/<app-slug>/readings/v2/`.
        public var applicationSupport: URL
        /// This program's own `<app-slug>` to exclude from discovery; nil if this program stores readings outside `n-uf/`. An
        /// exchange leaves its `owner` out either way.
        public var ownSlug: String?

        public init(applicationSupport: URL, ownSlug: String? = nil) {
            self.applicationSupport = applicationSupport
            self.ownSlug = ownSlug
        }
    }

    /// Validates an `<app-slug>` against `^[a-z0-9][a-z0-9._-]{0,63}$`.
    public static func isValidSlug(_ slug: String) -> Bool {
        PeerFolders.isValidSlug(slug)
    }

    /// Validates `<applicationSupport>/n-uf/<app-slug>/readings/v2/` and returns each store root `<applicationSupport>/n-uf/<app-slug>`
    /// (never the `readings/v2` below it), then any explicit `legacyStores` (store roots too), deduplicating canonical realpaths and
    /// ignoring missing or unreadable `n-uf/` directories cleanly.
    public static func discover(applicationSupport: URL, ownSlug: String? = nil, legacyStores: [URL] = []) -> [URL] {
        PeerFolders.discover(under: applicationSupport, ownSlug: ownSlug, legacyStores: legacyStores, maxDiscovered: maxDiscovered)
    }

    internal static func discover(applicationSupport: URL, ownSlug: String? = nil, legacyStores: [URL] = [], excludingStore: URL?) -> [URL] {
        PeerFolders.discover(
            under: applicationSupport,
            ownSlug: ownSlug,
            legacyStores: legacyStores,
            excludingStore: excludingStore,
            maxDiscovered: maxDiscovered
        )
    }
}
