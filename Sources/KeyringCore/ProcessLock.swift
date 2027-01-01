import Foundation

/// A lock that macOS releases by itself when the process ends.
final class ProcessLock {
    private let fd: Int32
    init?(_ file: URL) {
        fd = open(file.path, O_RDWR | O_CREAT | O_NOFOLLOW | O_CLOEXEC, 0o600)
        guard fd >= 0 else { return nil }
        guard flock(fd, LOCK_EX | LOCK_NB) == 0 else {
            close(fd)
            return nil
        }
    }
    func release() { flock(fd, LOCK_UN) }
    deinit { close(fd) }
}
