// AgentUsageDirect · one reader of the library: made, resumed, spoken to and given back. Every failure is an error; none traps.

import AgentUsageExchange
internal import CAgentUsageDirect
import Foundation

/// The library's reader (`AuReader`). `@unchecked Sendable`: the pointer never changes, the library runs the calls on one reader one
/// after the other behind a lock of its own, and it is released only here, when nothing can be inside a call any more.
final class ReaderHandle: @unchecked Sendable {
    private let reader: OpaquePointer

    private init(_ make: (UnsafeMutablePointer<UnsafeMutablePointer<CChar>?>) -> OpaquePointer?) throws(AgentUsageError) {
        var said: UnsafeMutablePointer<CChar>?
        guard let r = make(&said) else {
            // (the refusal is an error object, which decoding throws as one)
            _ = try Wire.decode(Nothing.self, Wire.take(said))
            throw AgentUsageError(.internal, "no reader and no reason")
        }
        reader = r
    }
    private struct Nothing: Decodable {}

    deinit { au_reader_free(reader) }

    /// A reader that has read nothing yet.
    convenience init(firstFetch: Date, linked: SeatWire?, timing: ReaderTiming) throws(AgentUsageError) {
        struct Config: Encodable { var firstFetch: Date, linked: SeatWire?, timing: ReaderTiming }
        let text = try Wire.text(Config(firstFetch: firstFetch, linked: linked, timing: timing))
        try self.init { au_reader_new(text, $0) }
    }

    /// A reader from what an earlier run of the program saved. Resumed, not restored as it was: a read that was under way then will
    /// never be answered, and a reader that waits for it would never read again.
    convenience init(resuming snapshot: String) throws(AgentUsageError) {
        try self.init { au_reader_resume(snapshot, $0) }
    }

    func handle(_ event: ReaderEvent) throws(AgentUsageError) -> ReaderStep { try Wire.ask({ au_reader_handle(self.reader, $0) }, event) }

    func view(at now: Date) throws(AgentUsageError) -> ReaderView { try Wire.decode(ReaderView.self, Wire.take(au_reader_view(reader, now.timeIntervalSince1970))) }

    /// The whole state as the library's own text: kept and handed back, never read. No token is in it.
    func snapshot() throws(AgentUsageError) -> String {
        let data = try Wire.take(au_reader_snapshot(reader))
        // (a refusal is text too: it must never be saved as a reader)
        _ = try Wire.decode(Nothing.self, data)
        return String(decoding: data, as: UTF8.self)
    }
}
