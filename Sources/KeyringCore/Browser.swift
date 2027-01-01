import Foundation

/// Talks to a browser on this Mac only. The address is always built here from a port number; nothing the browser sends can change it.
enum Browser {
    private final class NoRedirects: NSObject, URLSessionTaskDelegate {
        func urlSession(
            _ s: URLSession, task: URLSessionTask, willPerformHTTPRedirection r: HTTPURLResponse, newRequest: URLRequest,
            completionHandler: @escaping (URLRequest?) -> Void
        ) { completionHandler(nil) }
    }
    static let session: URLSession = {
        let c = URLSessionConfiguration.ephemeral
        c.connectionProxyDictionary = [:]
        c.urlCache = nil
        c.httpCookieStorage = nil
        c.urlCredentialStorage = nil
        c.timeoutIntervalForRequest = 5
        return URLSession(configuration: c, delegate: NoRedirects(), delegateQueue: nil)
    }()
    static func get(_ port: Int, _ path: String, method: String = "GET") async throws -> Any {
        var request = URLRequest(url: URL(string: "http://127.0.0.1:\(port)\(path)")!)
        request.httpMethod = method
        guard let (data, response) = try? await session.data(for: request),
            (response as? HTTPURLResponse)?.statusCode == 200,
            let value = try? JSONSerialization.jsonObject(with: data)
        else { throw KeyringError.browserUnreachable }
        return value
    }
    struct Tab { let id: String, url: String }
    static func tab(_ value: Any) -> Tab? {
        guard let v = value as? [String: Any], v["type"] as? String == "page", let id = v["id"] as? String,
            let url = v["url"] as? String,
            (1...64).contains(id.count),
            id.utf8.allSatisfy({ ($0 >= 48 && $0 <= 57) || ($0 >= 65 && $0 <= 90) || ($0 >= 97 && $0 <= 122) || $0 == 45 })
        else { return nil }
        return Tab(id: id, url: url)
    }
    static func tabs(_ port: Int) async throws -> [Tab] {
        (try await get(port, "/json/list") as? [Any] ?? []).compactMap(tab)
    }
    static func open(_ port: Int, _ url: String) async throws -> Tab {
        guard
            let tab = tab(
                try await get(
                    port, "/json/new?" + url.addingPercentEncoding(withAllowedCharacters: .alphanumerics)!, method: "PUT"))
        else { throw KeyringError.browserUnreachable }
        return tab
    }
}

/// One connection to one tab (Chrome DevTools Protocol). Error texts from the browser are dropped, because they could hold page text.
final class CDP: @unchecked Sendable {
    struct Failed: Error { let connectionLost: Bool }
    private let task: URLSessionWebSocketTask, lock = NSLock()
    private var waiting: [Int: CheckedContinuation<[String: Any], Error>] = [:], next = 0, lost = false

    init(port: Int, target: String) throws {
        guard let url = URL(string: "ws://127.0.0.1:\(port)/devtools/page/\(target)") else {
            throw KeyringError.browserUnreachable
        }
        task = Browser.session.webSocketTask(with: url)
        task.maximumMessageSize = 16 << 20
        task.resume()
        listen()
    }
    func close() { task.cancel(with: .normalClosure, reason: nil) }

    private func listen() {
        task.receive { [weak self] result in
            guard let self else { return }
            guard case .success(let message) = result else {
                let all = lock.withLock {
                    self.lost = true
                    let w = self.waiting
                    self.waiting = [:]
                    return w
                }
                all.values.forEach { $0.resume(throwing: Failed(connectionLost: true)) }
                return
            }
            var data = Data()
            switch message {
            case .string(let s): data = Data(s.utf8)
            case .data(let d): data = d
            @unknown default: break
            }
            if let v = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any], let id = v["id"] as? Int {
                let r = v["result"] as? [String: Any]
                finish(id, r.map { .success($0) } ?? .failure(Failed(connectionLost: false)))
            }
            listen()
        }
    }
    private func finish(_ id: Int, _ result: Result<[String: Any], Error>) {
        lock.withLock { waiting.removeValue(forKey: id) }?.resume(with: result)
    }

    func call(_ method: String, _ params: [String: Any] = [:], seconds: Double = 5) async throws -> [String: Any] {
        let id = lock.withLock {
            next += 1
            return next
        }
        let text = String(
            decoding: try JSONSerialization.data(withJSONObject: ["id": id, "method": method, "params": params]),
            as: UTF8.self)
        let timer = Task {
            try await Task.sleep(for: .seconds(seconds))
            self.finish(id, .failure(Failed(connectionLost: false)))
        }
        defer { timer.cancel() }
        return try await withCheckedThrowingContinuation { c in
            if lock.withLock({
                if lost { return true }
                waiting[id] = c
                return false
            }) {
                return c.resume(throwing: Failed(connectionLost: true))
            }
            task.send(.string(text)) { [weak self] in
                if $0 != nil { self?.finish(id, .failure(Failed(connectionLost: true))) }
            }
        }
    }
}
