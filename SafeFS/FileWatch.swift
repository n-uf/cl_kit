// SafeFS · a watch on files and folders by the kernel's own word (kqueue, through a dispatch source), instead of looking every
// second. macOS only.
//
// Each path is opened for events only (O_EVTONLY: it keeps no disk from being ejected and reads nothing) and never through a
// link: where a link has the name, the link itself is watched (replaced, removed), not what it points at. A path that isn't there
// is watched for through the nearest folder above it that is (a link to a folder there, as /tmp is one, is looked through). When
// there is nothing to watch, nothing stays open. A file replaced by a rename is another file: its watch is set up again on the new
// one. Whatever the kernel might not say (a disk that sends no events), a look every `sweep` seconds catches.

#if canImport(Darwin)
import Foundation
import os

public final class FileWatch: Sendable {
    private struct Watched { var source: any DispatchSourceFileSystemObject; var at: String; var device: dev_t; var file: ino_t }
    private struct State {
        var paths: [String] = []
        /// By the path asked for: the source on it, or on the folder above it.
        var watched: [String: Watched] = [:]
        var sweep: (any DispatchSourceTimer)?
        var told = false
        var stopped = false
    }

    private let state = OSAllocatedUnfairLock(uncheckedState: State())
    private let queue: DispatchQueue
    private let settle: TimeInterval
    private let tell: @Sendable () -> Void

    /// `onChange` is called on `queue`, once for whatever changed within `settle` seconds (one write is often several events), and
    /// every `sweep` seconds whether anything did or not. It isn't called at the start: look once yourself after making this.
    public init(_ paths: [String], queue: DispatchQueue, sweep: TimeInterval = 30, settle: TimeInterval = 0.02,
                onChange: @escaping @Sendable () -> Void) {
        self.queue = queue; self.settle = settle; tell = onChange
        let t = DispatchSource.makeTimerSource(queue: queue)
        t.schedule(deadline: .now() + sweep, repeating: sweep, leeway: .milliseconds(Int(min(sweep, 60) * 100)))
        t.setEventHandler { [weak self] in
            guard let self else { return }
            self.arm()
            if !self.isStopped { self.tell() }
        }
        state.withLockUnchecked { $0.paths = paths; $0.sweep = t }
        t.resume()
        arm()
    }

    deinit { stop() }

    /// Watches these paths instead (those already watched stay as they are).
    public func watch(_ paths: [String]) {
        let same = state.withLockUnchecked { s in
            defer { s.paths = paths }
            return s.paths == paths
        }
        if !same { arm() }
    }

    /// Nothing is told after this returns, but for a call already on its way on the queue.
    public func stop() {
        let (sources, timer) = state.withLockUnchecked { s in
            s.stopped = true
            defer { s.watched = [:]; s.sweep = nil }
            return (s.watched.values.map(\.source), s.sweep)
        }
        sources.forEach { $0.cancel() }
        timer?.cancel()
    }

    private var isStopped: Bool { state.withLockUnchecked { $0.stopped } }

    /// Every path has its source on what is there now: the file itself, or the nearest folder above it.
    private func arm() {
        state.withLockUnchecked { s in
            guard !s.stopped else { return }
            for (path, w) in s.watched where !s.paths.contains(path) { w.source.cancel(); s.watched[path] = nil }
            for path in s.paths {
                let now = Self.nearest(path)
                if let w = s.watched[path], let now, w.at == now.at, w.device == now.device, w.file == now.file { continue }
                s.watched[path]?.source.cancel()
                s.watched[path] = now.flatMap(open)
            }
        }
    }

    /// What there is to watch at `at`, and how it is opened: `follow` for a link on the way to a path, `link` for one that has the
    /// path's own name.
    private struct Nearest { var at: String; var device: dev_t; var file: ino_t; var follow = false, link = false }

    /// What there is to watch for a path: itself, else the nearest folder above it.
    private static func nearest(_ path: String) -> Nearest? {
        // (with a slash at its end the system looks at a link through it)
        let path = TempFolder.unslashed(path)
        var p = path
        while true {
            var st = stat()
            if lstat(p, &st) == 0 {
                let kind = st.st_mode & S_IFMT
                if p == path || kind == S_IFDIR { return Nearest(at: p, device: st.st_dev, file: st.st_ino, link: kind == S_IFLNK) }
                // (a link on the way, /tmp and the like, is looked through; anything else in the way is the end of it)
                guard kind == S_IFLNK, stat(p, &st) == 0, (st.st_mode & S_IFMT) == S_IFDIR else { return nil }
                return Nearest(at: p, device: st.st_dev, file: st.st_ino, follow: true)
            }
            let up = (p as NSString).deletingLastPathComponent
            guard !up.isEmpty, up != p else { return nil }
            p = up
        }
    }

    private func open(_ what: Nearest) -> Watched? {
        // (O_SYMLINK opens a link itself; with O_NOFOLLOW beside it the system refuses one)
        let fd = Darwin.open(what.at, O_EVTONLY | O_CLOEXEC | O_NONBLOCK | (what.follow ? 0 : what.link ? O_SYMLINK : O_NOFOLLOW))
        guard fd >= 0 else { return nil }
        var st = stat()
        guard fstat(fd, &st) == 0, st.st_dev == what.device, st.st_ino == what.file else { close(fd); return nil }
        let src = DispatchSource.makeFileSystemObjectSource(fileDescriptor: fd, eventMask: [.write, .extend, .delete, .rename, .revoke, .link, .attrib],
                                                            queue: queue)
        src.setEventHandler { [weak self] in self?.changed() }
        src.setCancelHandler { close(fd) }
        src.resume()
        return Watched(source: src, at: what.at, device: what.device, file: what.file)
    }

    /// One event, on the queue: told once `settle` has passed, with the watches set up again first (a file replaced or made).
    private func changed() {
        let first = state.withLockUnchecked { s in
            defer { s.told = true }
            return !s.told && !s.stopped
        }
        guard first else { return }
        queue.asyncAfter(deadline: .now() + settle) { [weak self] in
            guard let self else { return }
            self.state.withLockUnchecked { $0.told = false }
            self.arm()
            if !self.isStopped { self.tell() }
        }
    }
}
#endif
