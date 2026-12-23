// AppLifecycle · removing an app's data: the writers stopped first (LifecycleGate), then the app's own steps, one after
// another in the order given, and a report of what was done. What the steps are (hooks taken out, folders to the Trash, a
// Keychain item) is the app's; nothing here names, moves or removes a file.

import Foundation

public struct DataRemoval: Sendable {
    public struct Step: Sendable {
        /// What it removes, in the app's words.
        public var name: String
        /// The steps after it make no sense without it (the hooks before the helper they run): when it fails, none of them runs.
        public var isRequired: Bool
        public var run: @Sendable () async throws -> Void

        public init(_ name: String, isRequired: Bool = false, run: @escaping @Sendable () async throws -> Void) {
            self.name = name; self.isRequired = isRequired; self.run = run
        }
    }

    public enum Outcome: Equatable, Sendable {
        case done
        case failed(String)
        /// A required step before it failed.
        case skipped
    }

    public struct Report: Equatable, Sendable {
        public struct Line: Equatable, Sendable {
            public var name: String
            public var outcome: Outcome
        }
        public var lines: [Line]
        /// Everything is gone.
        public var isComplete: Bool { lines.allSatisfy { $0.outcome == .done } }
    }

    public var steps: [Step]
    public init(_ steps: [Step]) { self.steps = steps }

    /// Drains `gate`, then runs the steps in order. Not stopped half-way by the caller's cancellation: a removal that began is
    /// finished. After it the gate stays closed: the app quits, or makes itself a new one.
    public func run(gate: LifecycleGate) async -> Report {
        let steps = self.steps
        return await Task {
            await gate.drain()
            var lines: [Report.Line] = [], stopped = false
            for s in steps {
                if stopped { lines.append(.init(name: s.name, outcome: .skipped)); continue }
                do {
                    try await s.run()
                    lines.append(.init(name: s.name, outcome: .done))
                } catch {
                    lines.append(.init(name: s.name, outcome: .failed(String(describing: error))))
                    stopped = s.isRequired
                }
            }
            return Report(lines: lines)
        }.value
    }
}
