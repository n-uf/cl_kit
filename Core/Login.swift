// ProfileCore · a sign-in: what a Claude Code sign-in item's text holds (never kept or logged). Getting that text and
// reading files stay in the app: the core never reads either.

import Foundation

public enum Login {
    case token(String, expiresAt: Date?, plan: String?)
    /// No Keychain item for the folder (`security` said "not found" for every account name tried).
    case notFound
    /// The read was refused or timed out (a locked Keychain, "Don't Allow", a prompt nobody answered).
    case denied
    /// An item is there and was read, but its text isn't a sign-in in a known form (not JSON, or JSON without
    /// claudeAiOauth.accessToken). Nothing of its content is kept or shown: only that it was there.
    case unreadable

    /// What `security -w` printed for an item that was read: the token, or `.unreadable`. Never logs or keeps the text.
    public static func parse(_ out: Data) -> Login {
        guard let data = decode(out),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let oauth = json["claudeAiOauth"] as? [String: Any],
              let token = oauth["accessToken"] as? String, !token.isEmpty
        else { return .unreadable }
        let expires = (oauth["expiresAt"] as? NSNumber).map { Date(timeIntervalSince1970: $0.doubleValue / 1000) }
        return .token(token, expiresAt: expires, plan: oauth["subscriptionType"] as? String)
    }

    /// `security -w` prints the stored text, or hex when it isn't plain text.
    static func decode(_ raw: Data) -> Data? {
        guard let text = String(data: raw, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines),
              !text.isEmpty else { return nil }
        if text.hasPrefix("{") { return Data(text.utf8) }
        guard text.count % 2 == 0, text.allSatisfy(\.isHexDigit) else { return nil }
        var bytes = [UInt8]()
        var i = text.startIndex
        while i < text.endIndex {
            let j = text.index(i, offsetBy: 2)
            guard let b = UInt8(text[i..<j], radix: 16) else { return nil }
            bytes.append(b)
            i = j
        }
        return Data(bytes)
    }
}
