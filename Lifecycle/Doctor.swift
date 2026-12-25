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
