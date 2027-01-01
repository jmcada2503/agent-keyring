import Foundation

/// What happened and when. It never holds a secret, a username or page text.
struct LogEntry: Codable {
    var time = Date()
    var event: String
    var program: String? = nil, reason: String? = nil, label: String? = nil, origin: String? = nil,
        path: String? = nil, result: String? = nil
}
struct ActivityLog {
    let file: URL
    func add(_ entry: LogEntry) {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = .withoutEscapingSlashes
        guard var data = try? encoder.encode(entry) else { return }
        data.append(10)
        var info = stat()
        if lstat(file.path, &info) == 0, info.st_size > 500_000 { rename(file.path, file.path + ".old") }
        try? PrivateFile.append(data, to: file)
    }
    func entries() -> [LogEntry] {
        guard let data = try? PrivateFile.read(file) else { return [] }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return data.split(separator: 10).compactMap { try? decoder.decode(LogEntry.self, from: $0) }
    }
}
