// AppLifecycle · the doctor: what an app found out about itself, as one value to show, and a text of it that can be sent to
// someone else. It only reads: the checks are the app's own closures, each a look that changes nothing.
//
// Two forms, never mixed up: a `Report` holds what was found, for the app's own screen; `export()` and `exportJSON()` are the only
// way to text or JSON, and they always redact (Redactor): no address, account id, key, home folder or user name leaves with them.
// A report and its parts are not `Encodable` on purpose: an encoder given one directly would write what was found as it is.

import Foundation

public enum Doctor {
    public enum Status: String, Codable, Sendable, CaseIterable { case ok, note, warning, failed }

    public struct Finding: Equatable, Sendable {
        /// What was looked at ("Hooks", "Sign-in folder").
        public var name: String
        public var status: Status
        public var detail: String
        public init(_ name: String, _ status: Status, _ detail: String = "") { self.name = name; self.status = status; self.detail = detail }
    }

    public struct Section: Equatable, Sendable {
        public var title: String
        public var findings: [Finding]
        public init(_ title: String, _ findings: [Finding]) { self.title = title; self.findings = findings }
    }

    /// One look the app offers. It must only read.
    public struct Check: Sendable {
        public var section: String
        public var name: String
        public var look: @Sendable () async -> (Status, String)
        public init(_ section: String, _ name: String, look: @escaping @Sendable () async -> (Status, String)) {
            self.section = section; self.name = name; self.look = look
        }
    }

    public struct Report: Equatable, Sendable {
        public var app: String
        public var version: String
        public var system: String
        public var madeAt: Date
        public var sections: [Section]

        public init(app: String, version: String, system: String = ProcessInfo.processInfo.operatingSystemVersionString, madeAt: Date = Date(),
                    sections: [Section]) {
            self.app = app; self.version = version; self.system = system; self.madeAt = madeAt; self.sections = sections
        }

        /// The worst of the findings.
        public var status: Status {
            let all = sections.flatMap(\.findings).map(\.status)
            return Status.allCases.last { all.contains($0) } ?? .ok
        }

        /// The report with every text in it redacted.
        public func redacted(_ redactor: Redactor = Redactor()) -> Report {
            var r = self
            r.app = redactor.redact(app); r.version = redactor.redact(version); r.system = redactor.redact(system)
            r.sections = sections.map { s in
                Section(redactor.redact(s.title), s.findings.map { Finding(redactor.redact($0.name), $0.status, redactor.redact($0.detail)) })
            }
            return r
        }

        /// The redacted report as plain text, to be copied or sent.
        public func export(_ redactor: Redactor = Redactor()) -> String {
            let r = redacted(redactor)
            var lines = ["\(r.app) \(r.version)", r.system, ISO8601DateFormatter().string(from: r.madeAt)]
            for s in r.sections {
                lines += ["", s.title]
                lines += s.findings.map { "  [\($0.status.rawValue)] \($0.name)" + ($0.detail.isEmpty ? "" : ": \($0.detail)") }
            }
            return lines.joined(separator: "\n") + "\n"
        }

        /// The redacted report as JSON.
        public func exportJSON(_ redactor: Redactor = Redactor()) throws -> Data {
            let e = JSONEncoder()
            e.outputFormatting = [.prettyPrinted, .sortedKeys]; e.dateEncodingStrategy = .iso8601
            return try e.encode(Redacted(self, redactor))
        }
    }

    /// The JSON's form: only ever made from a report by redacting it.
    private struct Redacted: Encodable {
        struct Finding: Encodable { var name: String, status: Status, detail: String }
        struct Section: Encodable { var title: String, findings: [Finding] }
        var app: String, version: String, system: String, madeAt: Date, sections: [Section]

        init(_ report: Report, _ redactor: Redactor) {
            let r = report.redacted(redactor)
            app = r.app; version = r.version; system = r.system; madeAt = r.madeAt
            sections = r.sections.map { s in Section(title: s.title, findings: s.findings.map { Finding(name: $0.name, status: $0.status, detail: $0.detail) }) }
        }
    }

    /// Runs the checks one after another, their sections in the order they are first named.
    public static func examine(app: String, version: String, _ checks: [Check]) async -> Report {
        var sections: [Section] = []
        for c in checks {
            let (status, detail) = await c.look()
            let f = Finding(c.name, status, detail)
            if let i = sections.firstIndex(where: { $0.title == c.section }) { sections[i].findings.append(f) } else { sections.append(Section(c.section, [f])) }
        }
        return Report(app: app, version: version, sections: sections)
    }
}

/// Takes what names a person or opens a door out of a text: addresses, ids, keys, the home folder and the user's name. When in
/// doubt it takes out more: a report that lost a harmless word can still be read, one that kept a key can't be called back.
public struct Redactor: Sendable {
    /// The user's home folder and short name, and any other words to take out (an organisation's name, a profile's).
    public var home: String
    public var user: String
    public var names: [String]

    public init(home: String = NSHomeDirectory(), user: String = NSUserName(), names: [String] = []) {
        self.home = home; self.user = user; self.names = names
    }

    /// In this order: a key may hold what looks like an id, an address a name.
    private static let patterns: [(String, String)] = [
        // a key by its start, or named as one ("token: …", "Bearer …")
        (#"\b(?:sk|pk|rk|ghp|gho|ghs|ghu|github_pat|xox[a-z])[-_][A-Za-z0-9_\-]{6,}"#, "<key>"),
        (#"(?i)\b(bearer|basic)\s+[A-Za-z0-9._~+/=\-]{6,}"#, "$1 <key>"),
        // (whatever the name begins with: oauth_token, anthropic_api_key, client_secret)
        (#"(?i)(?<![A-Za-z0-9_\-])([A-Za-z0-9_\-]*(?:token|key|secret|password))("?\s*[:=]\s*"?)[^\s",;}]+"#, "$1$2<key>"),
        // a signed token: two parts at least. ("eyJ" alone may stand in the middle of base64, whose rest would then be too short for the
        // rules below: they come first for that, and what they leave of it is the last rule's)
        (#"\beyJ[A-Za-z0-9_\-]+(?:\.[A-Za-z0-9_\-]+)+"#, "<key>"),
        // an address, whatever script it is written in
        (#"[^\s<>"'(),;:\[\]{}]+@[^\s<>"'(),;:\[\]{}]+"#, "<address>"),
        (#"(?i)\b[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}\b"#, "<id>"),
        // anyone's home folder (before the long runs: one of them could take a part of a name and leave the rest)
        (#"/(?:Users|home)/[^/\s"':,;)]+"#, "~"),
        // a long run of letters and digits together: a key or an id of a form not known here. First base64 with its slashes: small
        // and capital letters, and a digit right beside a letter, which a plain path (node/24, word/1) doesn't have
        (#"\b(?=[A-Za-z0-9_\-+/=]*[a-z])(?=[A-Za-z0-9_\-+/=]*[A-Z])(?=[A-Za-z0-9_\-+/=]*(?:[A-Za-z+][0-9]|[0-9][A-Za-z+]))[A-Za-z0-9_\-+/=]{24,}"#, "<id>"),
        (#"\b(?=[A-Za-z0-9_\-+=]*[0-9])(?=[A-Za-z0-9_\-+=]*[A-Za-z])[A-Za-z0-9_\-+=]{24,}"#, "<id>"),
        // a short part of a signed token, cut off from the others
        (#"\beyJ[A-Za-z0-9_\-]+"#, "<key>"),
    ]

    /// This user's home folder as a text may have it: as given, its links resolved, and with and without the /private that the
    /// system's /tmp, /var and /etc lead to. The longest first, as one may be a part of another.
    private var homes: [String] {
        var all = Set<String>()
        for var h in [home, URL(fileURLWithPath: home).resolvingSymlinksInPath().path] {
            while h.count > 1, h.hasSuffix("/") { h.removeLast() }
            guard h.count > 1 else { continue }
            all.insert(h)
            for top in ["/tmp/", "/var/", "/etc/"] {
                if h.hasPrefix(top) { all.insert("/private" + h) }
                if h.hasPrefix("/private" + top) { all.insert(String(h.dropFirst("/private".count))) }
            }
        }
        return all.sorted { $0.count > $1.count }
    }

    public func redact(_ text: String) -> String {
        var t = text
        // this user's home first, by its exact path (it may hold spaces)
        for h in homes { t = t.replacingOccurrences(of: h, with: "~", options: .caseInsensitive) }
        for (pattern, with) in Self.patterns { t = t.replacingOccurrences(of: pattern, with: with, options: .regularExpression) }
        // names, whole words only, the longest first (a name inside another)
        for name in (names + [user]).filter({ $0.count > 1 }).sorted(by: { $0.count > $1.count }) {
            t = t.replacingOccurrences(of: #"(?i)(?<![\p{L}\p{N}])\#(NSRegularExpression.escapedPattern(for: name))(?![\p{L}\p{N}])"#,
                                       with: "<name>", options: .regularExpression)
        }
        return t
    }
}
