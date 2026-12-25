// AppLifecycle · the update check: whether a newer release of an app is out on GitHub. It tells, nothing more: nothing is
// downloaded, opened or installed here.
//
// About once a day it asks GitHub for the repository's latest release (GET /repos/<owner>/<name>/releases/latest),
// anonymously: a session of its own that keeps nothing (no cookies, no cache), no token, and a User-Agent that is the
// repository's name. The release's tag (vYY.M.R) is compared with the app's version, each part as a number. Switched off
// (`enabled`), it makes no request at all.

import Foundation
import SafeFS
import os

/// Which tags are versions, and which is newer.
public enum ReleaseVersion {
    /// "v26.11.3" or "26.11.3" as [26, 11, 3]; anything else (a pre-release's ending, two parts, letters) is nil.
    public static func parse(_ s: String) -> [Int]? {
        var t = Substring(s.trimmingCharacters(in: .whitespacesAndNewlines))
        if t.first == "v" || t.first == "V" { t = t.dropFirst() }
        let parts = t.split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count == 3, parts.allSatisfy({ (1...6).contains($0.count) && $0.allSatisfy { $0.isASCII && $0.isNumber } }) else { return nil }
        return parts.compactMap { Int($0) }
    }

    /// `tag` is a version greater than `current`, part by part. False when either isn't one.
    public static func isNewer(_ tag: String, than current: String) -> Bool {
        guard let a = parse(tag), let b = parse(current) else { return false }
        return b.lexicographicallyPrecedes(a)
    }

    /// The tag as it is shown: "26.11.3".
    public static func shown(_ tag: String) -> String? { parse(tag)?.map(String.init).joined(separator: ".") }
}

public actor UpdateChecker {
    /// The repository, as GitHub writes it: "owner/name".
    public struct Repository: Equatable, Sendable {
        public let owner: String, name: String

        /// nil: not two names GitHub would take (letters, digits, "-", "_" and "."), so nothing else gets into the address.
        public init?(_ path: String) {
            let parts = path.split(separator: "/", omittingEmptySubsequences: false).map(String.init)
            func ok(_ s: String) -> Bool {
                (1...100).contains(s.count) && s != "." && s != ".."
                    && s.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || "-_.".contains($0)) }
            }
            guard parts.count == 2, parts.allSatisfy(ok) else { return nil }
            owner = parts[0]; name = parts[1]
        }

        var latest: URL { URL(string: "https://api.github.com/repos/\(owner)/\(name)/releases/latest")! }
        /// The page of the latest release.
        public var page: URL { URL(string: "https://github.com/\(owner)/\(name)/releases/latest")! }

        /// The release's own page when it is one of this repository's on github.com, else `page`.
        func page(_ given: String?) -> URL {
            guard let given, let u = URL(string: given), u.scheme == "https", u.host == "github.com", u.user == nil, u.port == nil,
                  u.path.lowercased().hasPrefix("/\(owner)/\(name)/releases/".lowercased()),
                  // (no way up, at the end either, nor one written with an encoded slash, which only `path` shows)
                  !u.pathComponents.contains(".."), !u.path.split(separator: "/").contains("..") else { return page }
            return u
        }
    }

    /// What asking came to.
    public enum Answer: Equatable, Sendable {
        case release(tag: String, page: String?)
        /// No release yet (404), or only a draft or a pre-release.
        case none
        /// GitHub's rate limit (403, 429), or an answer that couldn't be read: the next day.
        case notNow
        /// No answer: again in an hour.
        case offline
    }

    /// A newer release to tell of.
    public struct Update: Equatable, Sendable {
        public var version: String
        public var page: URL
    }

    /// What is kept between runs: when it last asked, and the newest release seen.
    struct Kept: Codable, Equatable { var lastCheck: Date?; var latest: String?; var page: String? }

    public static let interval: TimeInterval = 24 * 3600
    public static let retryAfterOffline: TimeInterval = 3600
    public static let responseMaxBytes: Int = 1 << 20

    private let repository: Repository
    private let current: String
    private let file: URL?
    private let enabled: @Sendable () -> Bool
    private let ask: @Sendable (Repository) async -> Answer
    private let now: @Sendable () -> Date
    private var kept: Kept
    private var asking = false

    /// `current`: the app's own version. `file`: where what is kept goes (nil: nowhere, so it asks again on the next run).
    /// `enabled`: the app's setting, asked each time. `ask` and `now` are parameters for the checks.
    public init(repository: Repository, current: String, file: URL?, enabled: @escaping @Sendable () -> Bool,
                ask: @escaping @Sendable (Repository) async -> Answer = UpdateChecker.github, now: @escaping @Sendable () -> Date = { Date() }) {
        self.repository = repository; self.current = current; self.file = file; self.enabled = enabled; self.ask = ask; self.now = now
        kept = file.flatMap(Self.load) ?? Kept()
    }

    /// The newer release to tell of, or nil: none known, not newer than this app (after an update the notice goes by itself),
    /// or the check is off.
    public var available: Update? {
        guard enabled(), let v = kept.latest, ReleaseVersion.isNewer(v, than: current) else { return nil }
        return Update(version: v, page: repository.page(kept.page))
    }

    /// Asks, if it is on and a day has passed since it last asked; else nothing at all. The newer release, as `available`. In a
    /// task that was cancelled nothing is asked, and an answer that comes after is dropped: nothing is noted or written any more.
    @discardableResult
    public func checkIfDue() async -> Update? {
        let t = now()
        guard !Task.isCancelled, enabled(), !asking, kept.lastCheck.map({ t < $0 || t.timeIntervalSince($0) >= Self.interval }) ?? true else { return available }
        asking = true
        defer { asking = false }
        // written down before the answer: a restart meanwhile doesn't ask again
        kept.lastCheck = t
        save()
        let answer = await ask(repository)
        guard !Task.isCancelled else { return available }
        switch answer {
        case .release(let tag, let page):
            kept.latest = ReleaseVersion.shown(tag)
            kept.page = kept.latest == nil ? nil : page
        case .none: kept.latest = nil; kept.page = nil
        case .notNow: break                                                       // what was known stays
        case .offline: kept.lastCheck = t.addingTimeInterval(Self.retryAfterOffline - Self.interval)
        }
        save()
        return available
    }

    /// Looks a little after a launch (not in it), then once an hour whether a day has passed, until the task is cancelled. `tell`
    /// is called when what there is to tell changed.
    public func run(firstAfter delay: TimeInterval = .random(in: 45...90), tell: @escaping @Sendable (Update?) -> Void) async {
        var last = available
        if last != nil { tell(last) }
        var wait = delay
        while (try? await Task.sleep(nanoseconds: UInt64(max(0, wait) * 1e9))) != nil {
            let u = await checkIfDue()
            if u != last { last = u; tell(u) }
            wait = 3600
        }
    }

    private static func load(_ file: URL) -> Kept? {
        guard let folder = try? Folder(file.deletingLastPathComponent().path, followingLink: true),
              let data = try? folder.read(file.lastPathComponent, max: 64 << 10) else { return nil }
        let d = JSONDecoder()
        d.dateDecodingStrategy = .iso8601
        return try? d.decode(Kept.self, from: data)
    }

    private func save() {
        guard let file else { return }
        let e = JSONEncoder()
        e.outputFormatting = [.prettyPrinted, .sortedKeys]; e.dateEncodingStrategy = .iso8601
        // (the folder is the app's: never made here, so a check that ends late can't bring a removed one back)
        guard let data = try? e.encode(kept), let folder = try? Folder(file.deletingLastPathComponent().path, followingLink: true) else { return }
        try? folder.replace(file.lastPathComponent, data)
    }

    // MARK: GitHub

    static func sessionConfiguration() -> URLSessionConfiguration {
        let c = URLSessionConfiguration.ephemeral
        c.httpCookieStorage = nil; c.httpShouldSetCookies = false; c.urlCache = nil; c.urlCredentialStorage = nil
        c.timeoutIntervalForRequest = 15; c.timeoutIntervalForResource = 30
        return c
    }

    /// Streams a response with a strict byte cap (`maxBytes`) and no caching, cancelling immediately if `expectedContentLength`
    /// or received bytes exceed the cap.
    private final class CappedDelegate: NSObject, URLSessionDataDelegate, @unchecked Sendable {
        // Sendable: `maxBytes` is immutable and all mutable state is guarded by `lock`.
        enum Outcome: Sendable {
            case response(status: Int, data: Data)
            case tooLarge
            case failed
        }

        private struct State {
            var status: Int?
            var data = Data()
            var tooLarge = false
            var task: URLSessionDataTask?
            var continuation: CheckedContinuation<Outcome, Never>?
            var finished = false
            var cancelled = false
        }

        let maxBytes: Int
        private let lock = OSAllocatedUnfairLock(initialState: State())

        init(maxBytes: Int) { self.maxBytes = maxBytes }

        /// Registers `task` and `continuation`. If the Swift task was already cancelled before `start`, resolves immediately
        /// without resuming the network task (an unresumed URLSessionTask never calls `didCompleteWithError`).
        func start(task: URLSessionDataTask, continuation: CheckedContinuation<Outcome, Never>) {
            let resumeNow: CheckedContinuation<Outcome, Never>? = lock.withLock { state in
                if state.cancelled || state.finished {
                    state.finished = true
                    return continuation
                }
                state.task = task
                state.continuation = continuation
                return nil
            }
            if let resumeNow {
                task.cancel()
                resumeNow.resume(returning: .failed)
            } else {
                task.resume()
            }
        }

        func cancel() {
            let task: URLSessionDataTask? = lock.withLock { state in
                state.cancelled = true
                return state.task
            }
            task?.cancel()
        }

        func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive response: URLResponse,
                        completionHandler: @escaping (URLSession.ResponseDisposition) -> Void) {
            let allow: Bool = lock.withLock { state in
                guard !state.finished, !state.cancelled else { return false }
                state.status = (response as? HTTPURLResponse)?.statusCode
                if response.expectedContentLength > Int64(maxBytes) {
                    state.tooLarge = true
                    return false
                }
                return true
            }
            completionHandler(allow ? .allow : .cancel)
        }

        func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
            let overLimit: Bool = lock.withLock { state in
                guard !state.finished, !state.tooLarge, !state.cancelled else { return true }
                if state.data.count + data.count > maxBytes {
                    state.tooLarge = true
                    state.data.removeAll(keepingCapacity: false)
                    return true
                }
                state.data.append(data)
                return false
            }
            if overLimit { dataTask.cancel() }
        }

        func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, willCacheResponse proposedResponse: CachedURLResponse,
                        completionHandler: @escaping (CachedURLResponse?) -> Void) {
            completionHandler(nil)
        }

        func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: (any Error)?) {
            finish(error: error)
        }

        func urlSession(_ session: URLSession, didBecomeInvalidWithError error: (any Error)?) {
            finish(error: error ?? URLError(.cancelled))
        }

        private func finish(error: (any Error)?) {
            let resolved: (CheckedContinuation<Outcome, Never>, Outcome)? = lock.withLock { state in
                guard !state.finished else { return nil }
                state.finished = true
                let continuation = state.continuation
                state.continuation = nil
                state.task = nil
                let body = state.data
                state.data.removeAll(keepingCapacity: false)
                guard let continuation else { return nil }
                if state.tooLarge { return (continuation, .tooLarge) }
                if error == nil, let status = state.status { return (continuation, .response(status: status, data: body)) }
                return (continuation, .failed)
            }
            if let (continuation, outcome) = resolved {
                continuation.resume(returning: outcome)
            }
        }
    }

    @Sendable static func fetch(_ request: URLRequest, configuration: URLSessionConfiguration = sessionConfiguration(),
                                maxBytes: Int = responseMaxBytes) async -> Answer {
        let delegate = CappedDelegate(maxBytes: maxBytes)
        let session = URLSession(configuration: configuration, delegate: delegate, delegateQueue: nil)
        defer { session.finishTasksAndInvalidate() }
        let outcome = await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                let task = session.dataTask(with: request)
                delegate.start(task: task, continuation: continuation)
            }
        } onCancel: {
            delegate.cancel()
        }
        switch outcome {
        case .response(let status, let data): return answer(status: status, data)
        case .tooLarge: return .notNow
        case .failed: return .offline
        }
    }

    @Sendable public static func github(_ repository: Repository) async -> Answer {
        var r = URLRequest(url: repository.latest)
        r.setValue(repository.name, forHTTPHeaderField: "User-Agent")
        r.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        return await fetch(r)
    }

    /// GitHub's reply as an answer.
    static func answer(status: Int, _ data: Data) -> Answer {
        struct Release: Decodable { var tag_name: String; var html_url: String?; var draft: Bool?; var prerelease: Bool? }
        switch status {
        case 200:
            guard let r = try? JSONDecoder().decode(Release.self, from: data) else { return .notNow }
            return r.draft == true || r.prerelease == true ? .none : .release(tag: r.tag_name, page: r.html_url)
        case 404: return .none
        default: return .notNow
        }
    }
}
