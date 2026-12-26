import Foundation
import os
@testable import SafeNet

/// Answers in the network's place, by the request's whole address: nothing leaves the process.
///
/// `@unchecked Sendable`: URLProtocol isn't, but this one has no state of its own; what the tests see is in `book`, behind its lock.
final class StandIn: URLProtocol, @unchecked Sendable {
    enum Step: Sendable {
        case reply(Int, length: Int?)
        case body(Data)
        /// A 302 redirect to `to`. Set `deliverFallbackResponse: true` only when the redirect is expected to be
        /// refused: CFNetwork does not synthesize a response for a custom `URLProtocol` after `completionHandler(nil)`,
        /// whereas emitting `didReceive`/`didFinishLoading` after `wasRedirectedTo` on a followed redirect races
        /// CFNetwork's async `willPerformHTTPRedirection` callback and can finish the task with 302 instead of 200.
        case redirect(URL, deliverFallbackResponse: Bool = false)
        case fail(URLError.Code)
        case finish
    }

    private struct Book {
        var scripts: [URL: [Step]] = [:]
        var started: Set<URL> = [], stopped: Set<URL> = []
    }
    private static let book = OSAllocatedUnfairLock(initialState: Book())

    /// An address of its own that is answered with `steps`. A script without `.finish`, `.fail` or `.redirect` leaves the request open.
    /// So does a `.redirect` that is refused without `deliverFallbackResponse: true`: nothing more comes, and the request ends only by
    /// its timeout. A `.redirect` is the last step served.
    static func serve(_ address: String, _ steps: [Step]) -> URL {
        let url = URL(string: address + "/" + UUID().uuidString)!
        book.withLock { $0.scripts[url] = steps }
        return url
    }

    static func serve(_ steps: [Step]) -> URL { serve("https://api.example.com", steps) }

    static func started(_ url: URL) -> Bool { book.withLock { $0.started.contains(url) } }

    /// The session let go of the request (it ended, or was cancelled).
    static func stops(_ url: URL) async -> Bool { await comes { book.withLock { $0.stopped.contains(url) } } }
    static func starts(_ url: URL) async -> Bool { await comes { started(url) } }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        guard let url = request.url else { return }
        let steps = Self.book.withLock { b in b.started.insert(url); return b.scripts[url] }
        guard let steps else { client?.urlProtocol(self, didFailWithError: URLError(.cannotFindHost)); return }
        for step in steps {
            switch step {
            case .reply(let status, let length):
                var headers = ["Content-Type": "application/json"]
                if let length { headers["Content-Length"] = String(length) }
                let r = HTTPURLResponse(url: url, statusCode: status, httpVersion: "HTTP/1.1", headerFields: headers)!
                client?.urlProtocol(self, didReceive: r, cacheStoragePolicy: .allowed)
            case .body(let data): client?.urlProtocol(self, didLoad: data)
            case .redirect(let to, let deliverFallbackResponse):
                let r = HTTPURLResponse(url: url, statusCode: 302, httpVersion: "HTTP/1.1", headerFields: ["Location": to.absoluteString])!
                client?.urlProtocol(self, wasRedirectedTo: URLRequest(url: to), redirectResponse: r)
                if deliverFallbackResponse {
                    client?.urlProtocol(self, didReceive: r, cacheStoragePolicy: .notAllowed)
                    client?.urlProtocolDidFinishLoading(self)
                }
                return
            case .fail(let code): client?.urlProtocol(self, didFailWithError: URLError(code))
            case .finish: client?.urlProtocolDidFinishLoading(self)
            }
        }
    }

    override func stopLoading() {
        if let url = request.url { Self.book.withLock { _ = $0.stopped.insert(url) } }
    }

    /// A client's own configuration, with this in the network's place.
    static func instead(_ c: URLSessionConfiguration) -> URLSessionConfiguration {
        c.protocolClasses = [StandIn.self]
        return c
    }
}

/// `what` becomes true within a while (a busy machine's).
func comes(_ what: () -> Bool) async -> Bool {
    let end = ContinuousClock.now + .seconds(15)
    while ContinuousClock.now < end { if what() { return true }; try? await Task.sleep(for: .milliseconds(5)) }
    return what()
}

/// The same numbers on every run.
struct Seeded: RandomNumberGenerator {
    var state: UInt64
    init(_ seed: UInt64) { state = seed }
    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
}

/// How a request ended, to compare.
enum End: Equatable, Sendable { case answer(Int, Data), error(URLError.Code), other(String) }

func end(_ send: () async throws -> (Data, HTTPURLResponse)) async -> End {
    do { let (data, response) = try await send(); return .answer(response.statusCode, data) }
    catch let e as URLError { return .error(e.code) }
    catch { return .other("\(error)") }
}

func bytes(_ n: Int, using g: inout Seeded) -> Data { Data((0..<n).map { _ in UInt8.random(in: 0...255, using: &g) }) }

func pieces(_ data: Data, using g: inout Seeded) -> [Data] {
    var rest = data, out: [Data] = []
    while !rest.isEmpty { let n = Int.random(in: 1...rest.count, using: &g); out.append(Data(rest.prefix(n))); rest = Data(rest.dropFirst(n)) }
    return out
}
