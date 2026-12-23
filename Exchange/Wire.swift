// AgentUsageExchange · the one way over: a typed request to JSON, the library's text copied and given back, a typed answer or
// a typed error. Every call either module makes goes through here, so there is one place that frees and one that decodes.

import Foundation
internal import CAgentUsageV2

package enum Wire {
    /// A function of the library: a request's text in, an answer's out, which is `take`'s to free.
    package typealias Call = (UnsafePointer<CChar>?) -> UnsafeMutablePointer<CChar>?

    package static func ask<Answer: Decodable>(_ call: Call, _ request: some Encodable, as type: Answer.Type = Answer.self) throws(AgentUsageError) -> Answer {
        try decode(type, take(call(try text(request))))
    }

    /// The request's JSON. A number that isn't one (an infinity, a NaN) has none.
    package static func text(_ request: some Encodable) throws(AgentUsageError) -> String {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .secondsSince1970
        do { return String(decoding: try encoder.encode(request), as: UTF8.self) } catch { throw AgentUsageError(.badInput, "the request has no JSON form") }
    }

    /// The library's text as bytes of our own; the text itself is released.
    package static func take(_ text: UnsafeMutablePointer<CChar>?) throws(AgentUsageError) -> Data {
        guard let text else { throw AgentUsageError(.internal, "no answer") }
        defer { au_free(text) }
        return Data(bytes: text, count: strlen(text))
    }

    /// An answer, or the refusal that stands in its place.
    package static func decode<Answer: Decodable>(_ type: Answer.Type, _ data: Data) throws(AgentUsageError) -> Answer {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .custom(date)
        if let r = try? decoder.decode(Refusal.self, from: data) {
            throw AgentUsageError(r.kind.flatMap(AgentUsageError.Kind.init(rawValue:)) ?? .internal, r.error)
        }
        do { return try decoder.decode(type, from: data) } catch { throw AgentUsageError(.undecodable, place(error)) }
    }

    private struct Refusal: Decodable { let error: String, kind: String? }

    /// Seconds since 1970, or the library's words for a time without bound.
    @Sendable private static func date(_ decoder: any Decoder) throws -> Date {
        let c = try decoder.singleValueContainer()
        if let seconds = try? c.decode(Double.self) { return Date(timeIntervalSince1970: seconds) }
        switch try c.decode(String.self) {
        case "distantPast": return .distantPast
        case "distantFuture": return .distantFuture
        default: throw DecodingError.dataCorruptedError(in: c, debugDescription: "not a time")
        }
    }

    /// Which member of the answer was the trouble, never what it held.
    private static func place(_ error: any Error) -> String {
        let path: [any CodingKey]
        switch error as? DecodingError {
        case .keyNotFound(let key, let c)?: path = c.codingPath + [key]
        case .typeMismatch(_, let c)?, .valueNotFound(_, let c)?, .dataCorrupted(let c)?: path = c.codingPath
        default: path = []
        }
        return path.isEmpty ? "not the JSON the contract says" : "at " + path.map { $0.intValue.map(String.init) ?? $0.stringValue }.joined(separator: ".")
    }
}

extension Duration {
    /// In seconds, for the wire.
    package var seconds: Double { Double(components.seconds) + Double(components.attoseconds) / 1e18 }
}
