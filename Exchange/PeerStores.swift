// AgentUsageExchange · zero-edit peer-store discovery: finds peer v2 stores under `<applicationSupport>/n-uf/<app-slug>/readings/v2/`
// alongside any explicit legacy stores, delegating symlink, UID, slug, cap and realpath-deduplication invariants to SafeFS.

import Foundation
import SafeFS

public enum PeerStores {
    /// Maximum number of peer slugs discovered under `<applicationSupport>/n-uf/`.
    public static let maxDiscovered = PeerFolders.maxDiscovered

    /// Configuration for discovering peer stores under `<applicationSupport>/n-uf/<app-slug>/readings/v2/`.
    public struct Discovery: Equatable, Sendable {
        /// Base Application Support directory containing `n-uf/<app-slug>/readings/v2/`.
        public var applicationSupport: URL
        /// This program's own `<app-slug>` to exclude from discovery; nil if this program stores readings outside `n-uf/`.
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

    /// Scans `<applicationSupport>/n-uf/<app-slug>/readings/v2/` alongside any explicit `legacyStores`, deduplicating canonical
    /// realpaths and ignoring missing or unreadable `n-uf/` directories cleanly.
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
