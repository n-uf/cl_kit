// AgentUsageExchange · names of the contract (contract/v2): a seat's opaque key, a product, a source. Each holds only a text the
// contract allows, so none that came from another program's file or notice goes on unchecked.

import Foundation

/// An opaque name of a seat ("anthropic/s-9de432187002a1d3"). It says that two readings are of one seat, and nothing about who
/// sent one. Neither an id nor an address can be read out of it.
public struct SeatKey: RawRepresentable, Hashable, Codable, Sendable, CustomStringConvertible {
    public let rawValue: String

    public init?(rawValue: String) {
        let parts = rawValue.split(separator: "/", omittingEmptySubsequences: false)
        guard parts.count == 2, Names.isSlug(parts[0]) else { return nil }
        func hex(_ start: String) -> Bool {
            parts[1].hasPrefix(start) && parts[1].utf8.count == start.utf8.count + 16
                && parts[1].utf8.dropFirst(start.utf8.count).allSatisfy { (0x30...0x39).contains($0) || (0x61...0x66).contains($0) }
        }
        guard hex("s-") || hex("local-") || (parts[1].hasPrefix("named-") && Names.isSlug(parts[1].dropFirst(6))) else { return nil }
        self.rawValue = rawValue
    }

    /// "anthropic", "openai", …
    public var vendor: String { String(rawValue.prefix { $0 != "/" }) }
    /// Made from a vendor's own stable ids: the one kind that means the same seat to another program.
    public var isVendors: Bool { rawValue.dropFirst(vendor.count).hasPrefix("/s-") }
    public var description: String { rawValue }
}

/// What a seat is used through ("claude", "codex", "antigravity").
public struct Product: RawRepresentable, Hashable, Codable, Sendable {
    public let rawValue: String
    public init?(rawValue: String) { guard Names.isSlug(rawValue[...]) else { return nil }; self.rawValue = rawValue }
    private init(known: String) { rawValue = known }

    public static let claude = Product(known: "claude"), codex = Product(known: "codex"), antigravity = Product(known: "antigravity")
}

/// Who measured something, as the records name it ("claude_code").
public struct UsageSource: RawRepresentable, Hashable, Codable, Sendable {
    public let rawValue: String
    public init?(rawValue: String) { guard Names.isWord(rawValue) else { return nil }; self.rawValue = rawValue }
    private init(known: String) { rawValue = known }

    /// Claude Code, asked by a program.
    public static let claudeCode = UsageSource(known: "claude_code")
    /// The provider's own reply about a subscription.
    public static let subscriptionAPI = UsageSource(known: "subscription_api")
}

enum Names {
    private static func small(_ c: UInt8) -> Bool { (0x61...0x7A).contains(c) || (0x30...0x39).contains(c) }
    /// ^[a-z0-9][a-z0-9-]{0,31}$
    static func isSlug(_ s: Substring) -> Bool { (1...32).contains(s.utf8.count) && s.utf8.first != 0x2D && s.utf8.allSatisfy { small($0) || $0 == 0x2D } }
    /// ^[a-z0-9][a-z0-9_]{0,47}$
    static func isWord(_ s: String) -> Bool { (1...48).contains(s.utf8.count) && s.utf8.first != 0x5F && s.utf8.allSatisfy { small($0) || $0 == 0x5F } }
}
