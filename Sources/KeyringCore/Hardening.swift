import Darwin
import Foundation

enum Hardening {
    /// The hardened runtime signature (scripts/build.sh) keeps debuggers out.
    static func turnOffCoreDumps() {
        var none = rlimit(rlim_cur: 0, rlim_max: 0)
        setrlimit(RLIMIT_CORE, &none)
    }
    /// A program that starts this one can leave a channel open that hands it this process when it crashes, with all its memory.
    /// The hardened runtime does not close it, so it is closed here, before there is any secret.
    static func refuseCrashHandlers() {
        // Every kind of exception that may be set, including "crash" and "corpse", which EXC_MASK_ALL leaves out.
        let all: exception_mask_t = 0x3FFE
        let result = task_set_exception_ports(
            mach_task_self_, all, mach_port_t(MACH_PORT_NULL), exception_behavior_t(EXCEPTION_DEFAULT), THREAD_STATE_NONE)
        if result != KERN_SUCCESS { _exit(1) }
    }

    /// macOS can write every typed key to the system log if a user default asks for it, and any program can set one.
    static func turnOffTracing() {
        var off = UserDefaults.standard.volatileDomain(forName: UserDefaults.argumentDomain)
        let known = [
            "NSTraceEvents", "TSMTraceTrackpadIM", "TSMTraceEventInfo", "TSMTracePressAndHold", "TSMTraceIronwood",
            "TSMTraceAssistiveTouch", "TSMTraceCharacterPalette",
        ]
        let present = UserDefaults.standard.dictionaryRepresentation().keys.filter {
            $0.range(of: "trace|debug|log", options: [.regularExpression, .caseInsensitive]) != nil
        }
        for key in known + present { off[key] = false }
        UserDefaults.standard.setVolatileDomain(off, forName: UserDefaults.argumentDomain)
    }
    static func ownPath() -> String? { Program.path(of: getpid()) }

    /// Starts this program again with no environment at all, so that a variable set by an agent cannot turn on tracing in a system library.
    static func dropEnvironment() {
        var dirty = false
        var at = environ
        while let entry = at.pointee {
            if !String(cString: entry).hasPrefix("__CF_USER_TEXT_ENCODING=") { dirty = true }
            at += 1
        }
        guard dirty, let path = ownPath() else { return }
        var arguments = CommandLine.arguments.map { strdup($0) }
        arguments.append(nil)
        var empty: [UnsafeMutablePointer<CChar>?] = [nil]
        execve(path, &arguments, &empty)
        _exit(1)
    }
    /// Starts a copy of this program in the background, with nothing inherited: no variables, no open files, no terminal.
    static func startInBackground(_ arguments: [String]) throws {
        guard let path = ownPath() else { throw KeyringError.internalError }
        var attributes: posix_spawnattr_t?
        var files: posix_spawn_file_actions_t?
        posix_spawnattr_init(&attributes)
        posix_spawn_file_actions_init(&files)
        defer {
            posix_spawnattr_destroy(&attributes)
            posix_spawn_file_actions_destroy(&files)
        }
        posix_spawnattr_setflags(&attributes, Int16(POSIX_SPAWN_SETSID | POSIX_SPAWN_CLOEXEC_DEFAULT))
        posix_spawn_file_actions_addopen(&files, 0, "/dev/null", O_RDONLY, 0)
        for fd in Int32(1)...2 { posix_spawn_file_actions_addopen(&files, fd, "/dev/null", O_WRONLY, 0) }
        posix_spawn_file_actions_addchdir_np(&files, "/")
        var argv = ([path] + arguments).map { strdup($0) }
        argv.append(nil)
        defer { argv.forEach { free($0) } }
        var empty: [UnsafeMutablePointer<CChar>?] = [nil]
        var pid = pid_t()
        guard posix_spawn(&pid, path, &files, &attributes, &argv, &empty) == 0 else { throw KeyringError.internalError }
    }
}
