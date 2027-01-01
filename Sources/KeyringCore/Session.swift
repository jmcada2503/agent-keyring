import Foundation

protocol SessionClock {
    /// Seconds that keep counting while the Mac sleeps.
    func now() -> Double
    /// Seconds that stop while the Mac sleeps. A growing gap between the two means that it slept.
    func awake() -> Double
}
/// Seconds since the Mac started, including the time it slept. Changing the date does not change it.
struct SleepProofClock: SessionClock {
    init() {}
    func now() -> Double { Double(clock_gettime_nsec_np(CLOCK_MONOTONIC_RAW)) / 1e9 }
    func awake() -> Double { Double(clock_gettime_nsec_np(CLOCK_UPTIME_RAW)) / 1e9 }
}

/// The unlocked hour. Secrets live only here, only in memory. Every question checks the time first, so no timer has to fire.
final class Session {
    static let longest = 60, failureLimit = 2
    private let clock: SessionClock, guardLock = NSRecursiveLock()
    private var accounts: [Account] = [], endsAt: Double?, asleepBefore = 0.0, failures: [String: Int] = [:]
    enum Why: String { case time = "the time was up", slept = "the Mac slept" }
    private(set) var whyLocked: Why?
    init(clock: SessionClock) { self.clock = clock }

    private func safely<T>(_ body: () throws -> T) rethrows -> T {
        guardLock.lock()
        defer { guardLock.unlock() }
        return try body()
    }

    /// Sets the end of the hour. While unlocked, a second call changes nothing.
    func unlock(_ new: [Account], minutes: Int) {
        safely {
            guard !isUnlocked else {
                new.forEach { $0.wipe() }
                return
            }
            accounts = new
            failures = [:]
            whyLocked = nil
            asleepBefore = clock.now() - clock.awake()
            endsAt = clock.now() + Double(min(max(minutes, 1), Self.longest)) * 60
        }
    }
    var isUnlocked: Bool {
        safely {
            guard let endsAt else { return false }
            if clock.now() - clock.awake() - asleepBefore > 1 {
                whyLocked = .slept
            } else if clock.now() >= endsAt {
                whyLocked = .time
            } else {
                return true
            }
            lock()
            return false
        }
    }
    var minutesLeft: Int { safely { isUnlocked ? Int(((endsAt! - clock.now()) / 60).rounded(.up)) : 0 } }
    func lock() {
        safely {
            accounts.forEach { $0.wipe() }
            accounts = []
            endsAt = nil
            failures = [:]
        }
    }

    func account(_ label: String) throws -> Account {
        try safely {
            guard isUnlocked else { throw KeyringError.locked }
            guard let account = accounts.first(where: { $0.label == label }) else { throw KeyringError.unknownLabel }
            guard failures[label, default: 0] < Self.failureLimit else { throw KeyringError.tooManyFailures }
            return account
        }
    }
    /// Counted before the password is sent, and taken back only by a success, so an unclear result counts as a failure.
    func attemptStarted(_ label: String) { safely { failures[label, default: 0] += 1 } }
    func attemptSucceeded(_ label: String) { safely { failures[label] = 0 } }
    /// The page never sent the form, so the site did not see an attempt.
    func attemptNotSent(_ label: String) { safely { failures[label] = max(0, failures[label, default: 0] - 1) } }
}
