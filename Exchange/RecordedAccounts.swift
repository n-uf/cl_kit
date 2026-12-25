// AgentUsageExchange · who a Claude Code folder's record names, for an exchange whose app gave no reader of its own.
//
// ClaudeAuth's `FolderRecordReader` does this and more (it counts the changes); an app that has one hands it over
// (`Configuration.records`). This one is here so that the exchange needs no ClaudeAuth. Both take oauthAccount's named fields only,
// from a regular file of at most 64 MB, links followed, read again only when it changed. They differ in whose file it may be: this
// one takes only a file the effective user owns, the ownership rule of agent-usage's `ClaudeFolder::account()`;
// `FolderRecordReader` (`RecordFile.read`) doesn't look at the owner.

import Foundation
import os
import ProfileCore
import SafeFS

public final class RecordedAccounts: ClaudeCodeRecords {
    /// The file a path leads to, links followed: the same while nobody wrote it.
    private struct Stamp: Equatable { var device: dev_t, file: ino_t, size: off_t, seconds: Int, nanoseconds: Int }

    private static let max = 64 << 20
    private let kept = OSAllocatedUnfairLock<[String: (stamp: Stamp, account: ClaudeCodeAccount?)]>(initialState: [:])

    public init() {}

    public func account(of folder: ClaudeCodeFolder) -> ClaudeCodeAccount? {
        let path = folder.recordPath
        guard let stamp = Self.stamp(path) else { return nil }
        if let hit = kept.withLock({ $0[path] }), hit.stamp == stamp { return hit.account }
        let account = Self.read(path)
        // a read that a write overtook is given, never kept
        if Self.stamp(path) == stamp { kept.withLock { $0[path] = (stamp, account) } }
        return account
    }

    private static func stamp(_ path: String) -> Stamp? {
        var st = stat()
        guard stat(path, &st) == 0, (st.st_mode & S_IFMT) == S_IFREG else { return nil }
        return Stamp(device: st.st_dev, file: st.st_ino, size: st.st_size, seconds: st.st_mtimespec.tv_sec, nanoseconds: st.st_mtimespec.tv_nsec)
    }

    private static func read(_ path: String) -> ClaudeCodeAccount? {
        guard let data = try? bytes(path), let account = (try? JSONDecoder().decode(Record.self, from: data))?.account, account.names else { return nil }
        return account
    }

    /// What the file a path leads to holds: refused (`FSError.notOwned`) when it is another user's.
    static func bytes(_ path: String) throws -> Data {
        let file = URL(fileURLWithPath: path).resolvingSymlinksInPath()
        return try Folder(file.deletingLastPathComponent().path, followingLink: true).read(file.lastPathComponent, max: max)
    }

    /// A member that isn't text is as good as missing.
    private struct Record: Decodable {
        let account: ClaudeCodeAccount?
        private enum Key: String, CodingKey { case oauthAccount }
        private enum Field: String, CodingKey { case accountUuid, emailAddress, organizationUuid, organizationName, planDisplayName }
        init(from decoder: any Decoder) throws {
            guard let c = try? decoder.container(keyedBy: Key.self).nestedContainer(keyedBy: Field.self, forKey: .oauthAccount) else { account = nil; return }
            func text(_ f: Field) -> String? { try? c.decode(String.self, forKey: f) }
            account = ClaudeCodeAccount(accountID: text(.accountUuid), email: text(.emailAddress), organizationID: text(.organizationUuid),
                                        organizationName: text(.organizationName), plan: text(.planDisplayName), origin: .record)
        }
    }
}
