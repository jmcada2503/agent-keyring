import Foundation

/// Files that only this macOS user can read. Links are never followed.
enum PrivateFile {
    static func prepareFolder(_ url: URL) throws {
        let parent = url.deletingLastPathComponent()
        try? FileManager.default.createDirectory(at: parent, withIntermediateDirectories: true)
        if mkdir(url.path, 0o700) != 0 && errno != EEXIST { throw KeyringError.storage }
        var info = stat()
        guard lstat(url.path, &info) == 0, info.st_mode & S_IFMT == S_IFDIR, info.st_uid == getuid() else {
            throw KeyringError.unsafeFolder
        }
        if info.st_mode & 0o777 != 0o700, chmod(url.path, 0o700) != 0 { throw KeyringError.unsafeFolder }
    }
    static func read(_ url: URL, limit: Int = 1_000_000) throws -> Data {
        let fd = open(url.path, O_RDONLY | O_NOFOLLOW | O_CLOEXEC | O_NONBLOCK)
        guard fd >= 0 else { throw KeyringError.storage }
        defer { close(fd) }
        var info = stat()
        guard fstat(fd, &info) == 0, info.st_mode & S_IFMT == S_IFREG, info.st_uid == getuid(), info.st_size <= limit else {
            throw KeyringError.storage
        }
        return try FileHandle(fileDescriptor: fd, closeOnDealloc: false).readToEnd() ?? Data()
    }
    /// Replaces the file in one step. The temporary file sits in the same private folder and holds only what the final file holds.
    static func write(_ data: Data, to url: URL) throws {
        let temporary = url.deletingLastPathComponent().appendingPathComponent(".new-" + UUID().uuidString)
        let fd = open(temporary.path, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW | O_CLOEXEC, 0o600)
        guard fd >= 0 else { throw KeyringError.storage }
        do {
            try FileHandle(fileDescriptor: fd, closeOnDealloc: false).write(contentsOf: data)
            guard fsync(fd) == 0, close(fd) == 0, rename(temporary.path, url.path) == 0 else { throw KeyringError.storage }
        } catch {
            unlink(temporary.path)
            throw KeyringError.storage
        }
    }
    static func append(_ data: Data, to url: URL) throws {
        let fd = open(url.path, O_WRONLY | O_CREAT | O_APPEND | O_NOFOLLOW | O_CLOEXEC | O_NONBLOCK, 0o600)
        guard fd >= 0 else { throw KeyringError.storage }
        defer { close(fd) }
        try FileHandle(fileDescriptor: fd, closeOnDealloc: false).write(contentsOf: data)
    }
}
