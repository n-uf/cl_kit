// AgentUsageDirect · the model's rules as calls (`au_eval`): a reply read, a plan's facts, a purchase resolved. They are the library's,
// so an app has none of its own. Each is worked out in memory, with the time it is given: no file, no network, no clock.

import AgentUsageExchange
internal import CAgentUsageDirect
import Foundation

public enum UsageRules {
    /// Any operation of the library by its name (agent-usage's docs/model.md), in types of the caller's. An operation that may answer
    /// nothing is asked with an optional `Answer`.
    public static func eval<Answer: Decodable>(_ operation: String, _ input: some Encodable, as type: Answer.Type = Answer.self) throws(AgentUsageError) -> Answer {
        try eval(operation, text: Wire.text(input), as: type)
    }
    static func eval<Answer: Decodable>(_ operation: String, text: String, as type: Answer.Type) throws(AgentUsageError) -> Answer {
        try Wire.decode(type, Wire.take(au_eval(operation, text)))
    }

    /// The provider's usage reply. nil: there are no limits in it. `source`: how the app names where it came from.
    public static func usage(_ body: Data, now: Date, source: String) throws(AgentUsageError) -> DirectReading? {
        guard let text = String(data: body, encoding: .utf8) else { return nil }
        return try eval("usage.parse", Body(bodyText: text, now: now, source: source), as: Parsed?.self)?.reading
    }

    /// Claude Code's answer to a `get_usage` request, out of its whole output (one JSON object a line).
    public static func claudeCode(_ output: Data, request id: String, now: Date, source: String) throws(AgentUsageError) -> ClaudeCodeAnswer {
        // (line by line: an output cut inside a character loses that line, not the answer before it)
        let lines = output.split(separator: 0x0A).compactMap { String(data: Data($0), encoding: .utf8) }.joined(separator: "\n")
        let a = try eval("usage.claude_code", Output(output: lines, requestId: id, now: now, source: source), as: Answered.self)
        return ClaudeCodeAnswer(reading: a.usage?.reading, saidNoLimits: a.saidNoLimits)
    }
    public struct ClaudeCodeAnswer: Equatable, Sendable {
        public let reading: DirectReading?
        /// It answered, with no limits at all: a folder with no plan, or no sign-in.
        public let saidNoLimits: Bool
    }

    /// The provider's profile reply. nil: it isn't one.
    public static func profile(_ body: Data) throws(AgentUsageError) -> ProfileReply? {
        guard let text = String(data: body, encoding: .utf8) else { return nil }
        // (what isn't a JSON object at all is answered with nothing in it, not even a plan's empty facts)
        let reply = try eval("profile.parse", Body(bodyText: text), as: ProfileReply.self)
        return reply.plan == nil ? nil : reply
    }
    public struct ProfileReply: Decodable, Equatable, Sendable {
        public let email: String?, accountId: String?, organizationId: String?, organizationName: String?
        public let plan: PlanFacts?
        /// The names of the members the reply's two objects have, never what they hold: for a log of what form it had.
        public let accountKeys: [String], organizationKeys: [String]
    }

    /// Claude's status page's summary feed. nil: it isn't one.
    public static func claudeStatus(_ feed: Data, now: Date) throws(AgentUsageError) -> ClaudeStatusReply? {
        guard let text = String(data: feed, encoding: .utf8) else { return nil }
        return try eval("claude_status.parse", Feed(feedText: text, now: now), as: ClaudeStatusReply?.self)
    }
    public struct ClaudeStatusReply: Decodable, Equatable, Sendable {
        public struct Incident: Decodable, Equatable, Sendable { public let name: String, status: String, startedAt: Date? }
        /// The page's words for how a part is ("operational", "major_outage", …).
        public let overall: String, claudeCode: String, claudeAI: String, api: String
        public let overallText: String?
        public let incident: Incident?
        public let hasProblem: Bool, isOutage: Bool
        public let problem: String?, failureReason: String?
    }

    /// What was purchased and until when, out of a register of dated evidence. It acts on nothing.
    public static func resolve(_ register: SubscriptionRegister) throws(AgentUsageError) -> SubscriptionResult { try eval("subscription.resolve", register) }

    private struct Body: Encodable { var bodyText: String; var now: Date? = nil; var source: String? = nil }
    private struct Output: Encodable { var output: String, requestId: String, now: Date, source: String }
    private struct Feed: Encodable { var feedText: String, now: Date }
    private struct Parsed: Decodable { var reading: DirectReading? }
    private struct Answered: Decodable { var usage: Parsed?, saidNoLimits: Bool }
}
