import Darwin
import Foundation

struct Request: Codable {
    var command: String, label: String? = nil, port: Int? = nil, reason: String? = nil, minutes: Int? = nil
    var credential: Credential? = nil
}
/// The complete list of things the background process can ever say.
struct Reply: Codable {
    var ok: Bool, result: String
    var minutesLeft: Int? = nil, secondsToWait: Int? = nil, origin: String? = nil, path: String? = nil
    var secondsToPaste: Int? = nil
    static func failure(_ e: KeyringError) -> Reply { Reply(ok: false, result: e.rawValue) }
}

enum Peer {
    static func isAllowed(uid: uid_t) -> Bool { uid == getuid() }
    static func uid(of fd: Int32) -> uid_t? {
        var u = uid_t()
        var g = gid_t()
        return getpeereid(fd, &u, &g) == 0 ? u : nil
    }
    static func pid(of fd: Int32) -> pid_t {
        var p = pid_t()
        var size = socklen_t(MemoryLayout<pid_t>.size)
        getsockopt(fd, SOL_LOCAL, LOCAL_PEERPID, &p, &size)
        return p
    }
}

enum SocketClient {
    static func address(_ path: String) throws -> sockaddr_un {
        var a = sockaddr_un()
        a.sun_family = sa_family_t(AF_UNIX)
        guard path.utf8.count < MemoryLayout.size(ofValue: a.sun_path) else { throw KeyringError.storage }
        withUnsafeMutableBytes(of: &a.sun_path) { $0.copyBytes(from: path.utf8) }
        return a
    }
    static func withAddress<T>(_ path: String, _ body: (UnsafePointer<sockaddr>, socklen_t) -> T) throws -> T {
        var a = try address(path)
        return withUnsafePointer(to: &a) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { body($0, socklen_t(MemoryLayout<sockaddr_un>.size)) }
        }
    }
    static func make() -> Int32 {
        let fd = socket(AF_UNIX, SOCK_STREAM, 0)
        var on: Int32 = 1
        setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &on, socklen_t(MemoryLayout<Int32>.size))
        _ = fcntl(fd, F_SETFD, FD_CLOEXEC)
        return fd
    }
    /// Opens the socket that the background process listens on. Only this macOS user can reach it.
    static func listen(at path: String) -> Int32? {
        unlink(path)
        let fd = make()
        guard (try? withAddress(path) { bind(fd, $0, $1) }) == 0, chmod(path, 0o600) == 0, Darwin.listen(fd, 16) == 0 else {
            return nil
        }
        return fd
    }
    static func setTimeLimit(_ fd: Int32, seconds: Int) {
        var limit = timeval(tv_sec: seconds, tv_usec: 0)
        setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &limit, socklen_t(MemoryLayout<timeval>.size))
    }
    static func connect(to path: String) throws -> Int32 {
        let fd = make()
        guard try withAddress(path, { Darwin.connect(fd, $0, $1) }) == 0, let uid = Peer.uid(of: fd),
            Peer.isAllowed(uid: uid)
        else {
            close(fd)
            throw KeyringError.locked
        }
        return fd
    }
    static func readLine(_ fd: Int32, limit: Int) -> Data? {
        var out = Data()
        var byte = [UInt8](repeating: 0, count: 4096)
        while out.count <= limit {
            let n = recv(fd, &byte, byte.count, 0)
            guard n > 0 else { return nil }
            out.append(contentsOf: byte[0..<n])
            if let end = out.firstIndex(of: 10) { return out.prefix(upTo: end) }
        }
        return nil
    }
    static func write(_ data: Data, to fd: Int32) {
        let line = data + [10]
        _ = line.withUnsafeBytes { send(fd, $0.baseAddress!, $0.count, 0) }
    }
    /// Waits for the answer however long the approval prompt or the page takes. The other end closing counts as an answer.
    static func ask(_ request: Request, on fd: Int32) throws -> Reply {
        write(try JSONEncoder().encode(request), to: fd)
        guard let line = readLine(fd, limit: 10_000), let reply = try? JSONDecoder().decode(Reply.self, from: line) else {
            throw KeyringError.sessionUnavailable
        }
        return reply
    }
}
