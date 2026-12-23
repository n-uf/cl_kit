// ClaudeHooks · Waiting on you, the watch: a profile's board looked at the moment something about it changes, by the kernel's
// word: a line in the log, a session's status file, a session's process ending. Nothing is polled; a look every 30 seconds
// catches what the kernel can't say (a disk that sends no events) and the rows that end with time alone.

import Foundation
import Runs
import SafeFS

extension Waiting {
    /// (`@unchecked Sendable`: the board and `last` are touched on `queue` only.)
    public final class BoardWatch: @unchecked Sendable {
        private let queue = DispatchQueue(label: "cl_kit.hooks.board")
        private let board: Board
        private let onChange: @Sendable (Board.Update) -> Void
        private var last: [Row]?
        private var files: FileWatch?
        private var ends: ExitWatch?

        /// The board is this watch's from here on. `onChange` is told on a queue of the watch's own: once at the start, then whenever
        /// the rows changed or one arrived. `sweep`: how often it looks whatever the kernel said.
        public init(_ board: sending Board, sweep: TimeInterval = 30, onChange: @escaping @Sendable (Board.Update) -> Void) {
            self.board = board; self.onChange = onChange
            let log = board.log.path, sessions = (board.sessions.folder as NSString).appendingPathComponent("sessions")
            queue.async { [weak self, queue] in
                guard let self else { return }
                self.ends = ExitWatch(queue: queue) { [weak self] pid in
                    self?.board.sessions.ended(pid)
                    self?.look()
                }
                self.files = FileWatch([log, sessions], queue: queue, sweep: sweep) { [weak self] in self?.look() }
                self.look()
            }
        }

        deinit { ends?.stop(); files?.stop() }

        /// Nothing is told once this returns. (Not from inside `onChange`: it waits for a look under way.)
        public func stop() {
            queue.sync { ends?.stop(); files?.stop(); ends = nil; files = nil }
        }

        /// Looks now, as if something had changed.
        public func lookNow() { queue.async { [weak self] in self?.look() } }

        private func look() {
            guard let files, let ends else { return }                        // stopped
            let u = board.refresh()
            // each row's own status file and process
            let pids = Set(u.rows.compactMap(\.pid)), sessions = (board.sessions.folder as NSString).appendingPathComponent("sessions")
            files.watch([board.log.path, sessions] + pids.sorted().map { "\(sessions)/\($0).json" })
            ends.watch(pids)
            guard u.rows != last || !u.arrived.isEmpty else { return }
            last = u.rows
            onChange(u)
        }
    }
}
