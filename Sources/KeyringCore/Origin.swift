import Foundation

/// Scheme, host and port: what a browser calls an origin. Written the way the browser writes it.
struct Origin: Equatable, CustomStringConvertible {
    let description: String

    init(signInPage: String) throws {
        guard signInPage.utf8.allSatisfy({ $0 > 32 && $0 < 127 }), signInPage.count <= 2000,
            let parts = URLComponents(string: signInPage),
            let scheme = parts.scheme?.lowercased(), let host = parts.host?.lowercased(), !host.isEmpty,
            parts.user == nil, parts.password == nil, !host.contains("%")
        else { throw KeyringError.badSignInPage }
        let local = ["localhost", "127.0.0.1", "[::1]"].contains(host)
        guard scheme == "https" || (scheme == "http" && local) else { throw KeyringError.badSignInPage }
        if let port = parts.port, !(1...65535).contains(port) { throw KeyringError.badSignInPage }
        let standard = scheme == "https" ? 443 : 80
        description = "\(scheme)://\(host)" + (parts.port.map { $0 == standard ? "" : ":\($0)" } ?? "")
    }

    /// Exact text comparison. Browsers always report an origin in one normal form, so anything else is a different site.
    func matches(browserOrigin: String) -> Bool { browserOrigin == description }
}

/// The only thing about a page that is ever reported: its origin and path.
struct PageAddress: Equatable {
    let origin: String, path: String
    init(origin: String, path: String) {
        self.origin = origin
        self.path = path
    }
    init(_ url: String) {
        guard let parts = URLComponents(string: url), let scheme = parts.scheme?.lowercased(),
            ["http", "https"].contains(scheme),
            let host = parts.host
        else {
            origin = ""
            path = ""
            return
        }
        origin = "\(scheme)://\(host)" + (parts.port.map { ":\($0)" } ?? "")
        path = String(parts.percentEncodedPath.prefix(200))
    }
}
