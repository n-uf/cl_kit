// AgentUsageExchange · the lock a refresh of a seat holds, taken by this program instead: while it is held, no program of this user
// asks the seat's source. Its file is where the library says (au_v2_lock_path), never a path put together here.

import Foundation
import os

/// Held until `release()`, or until the last reference to it goes. The system lets go of it if the program dies.
public final class SeatLock: Sendable {
    public let path: String
    private let descriptor: OSAllocatedUnfairLock<Int32>

    private init(path: String, descriptor: Int32) { self.path = path; self.descriptor = OSAllocatedUnfairLock(initialState: descriptor) }
    deinit { release() }

    /// nil: another program holds it. The file is made when it isn't there and never removed (another program may be about to lock
    /// it); a link in its place is refused.
    static func take(_ path: String) throws(AgentUsageError) -> SeatLock? {
        let fd = open(path, O_RDWR | O_CREAT | O_NOFOLLOW | O_CLOEXEC, 0o600)
        guard fd >= 0 else { throw AgentUsageError(.internal, "the lock file can't be opened: \(String(cString: strerror(errno)))") }
        while flock(fd, LOCK_EX | LOCK_NB) != 0 {
            let code = errno
            if code == EINTR { continue }
            close(fd)
            if code == EWOULDBLOCK { return nil }
            throw AgentUsageError(.internal, "the lock can't be taken: \(String(cString: strerror(code)))")
        }
        return SeatLock(path: path, descriptor: fd)
    }

    public func release() {
        let fd = descriptor.withLock { d in defer { d = -1 }; return d }
        guard fd >= 0 else { return }
        flock(fd, LOCK_UN)
        close(fd)
    }
}
