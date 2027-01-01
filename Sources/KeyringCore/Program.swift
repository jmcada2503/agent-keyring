import Darwin
import Foundation

/// Finds out which program asked, by walking up from the process on the other end of the socket.
enum Program {
    static func path(of pid: pid_t) -> String? {
        var buffer = [CChar](repeating: 0, count: 4096)
        return proc_pidpath(pid, &buffer, UInt32(buffer.count)) > 0 ? String(cString: buffer) : nil
    }
    /// Every process of this macOS user that runs this same program.
    static func running() -> [pid_t] {
        let own = path(of: getpid())
        var pids = [pid_t](repeating: 0, count: 20_000)
        let size = proc_listpids(UInt32(PROC_UID_ONLY), getuid(), &pids, Int32(pids.count * MemoryLayout<pid_t>.size))
        return pids.prefix(Int(size) / MemoryLayout<pid_t>.size).filter { path(of: $0) == own }
    }
    static func parent(of pid: pid_t) -> pid_t? {
        var info = proc_bsdinfo()
        guard proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &info, Int32(MemoryLayout<proc_bsdinfo>.size)) > 0 else { return nil }
        return pid_t(info.pbi_ppid)
    }
    static func name(fromPath path: String) -> String {
        var parts = path.split(separator: "/").map(String.init)
        // Some programs are installed as <name>/versions/<number>.
        while parts.count > 1, let last = parts.last, last == "versions" || last.first!.isNumber { parts.removeLast() }
        return String(Prompt.plain(parts.last ?? "unknown").prefix(40))
    }
    private static let shells: Set<String> = [
        "sh", "bash", "zsh", "dash", "fish", "env", "login", "timeout", "xargs", "nohup", "agent-keyring",
        "agent-keyring-fake",
    ]

    /// For example "claude (in iTerm2)". A program can choose its own file name, so this is a hint and not a proof.
    static func describe(_ pid: pid_t) -> String {
        var names: [String] = []
        var current: pid_t? = pid
        for _ in 0..<24 {
            guard let p = current, p > 1 else { break }
            if let path = path(of: p) {
                let n = name(fromPath: path)
                if !shells.contains(n), names.last != n { names.append(n) }
            }
            current = parent(of: p)
        }
        guard let first = names.first else { return "an unknown program" }
        return names.count > 1 ? "\(first) (in \(names.last!))" : first
    }
}
