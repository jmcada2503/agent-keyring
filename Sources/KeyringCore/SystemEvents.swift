import CoreGraphics
import Foundation
import IOKit.pwr_mgt

/// Tells the background process at once when the screen locks or the Mac goes to sleep.
/// User switching and log out are found by `reasonToLock`, which is checked every second.
final class SystemEvents {
    static let realScreenLockName = "com.apple.screenIsLocked"
    // Two IOKit constants that Swift cannot import (kIOMessageSystemWillSleep and kIOMessageCanSystemSleep).
    static let willSleep: UInt32 = 0xe000_0280
    static let canSleep: UInt32 = 0xe000_0270

    private let lock: (String) -> Void
    private var powerPort: io_connect_t = 0
    private var notifier: io_object_t = 0

    init(screenLockName: String, lock: @escaping (String) -> Void) {
        self.lock = lock
        DistributedNotificationCenter.default().addObserver(forName: .init(screenLockName), object: nil, queue: nil) { _ in
            lock("the screen was locked")
        }
        var port: IONotificationPortRef?
        powerPort = IORegisterForSystemPower(
            Unmanaged.passUnretained(self).toOpaque(), &port,
            { me, _, type, argument in
                let events = Unmanaged<SystemEvents>.fromOpaque(me!).takeUnretainedValue()
                events.powerChanged(type)
                if type == SystemEvents.willSleep || type == SystemEvents.canSleep {
                    IOAllowPowerChange(events.powerPort, Int(bitPattern: argument))
                }
            }, &notifier)
        if let port {
            CFRunLoopAddSource(
                CFRunLoopGetMain(), IONotificationPortGetRunLoopSource(port).takeUnretainedValue(), .commonModes)
        }
    }

    func powerChanged(_ type: UInt32) {
        if type == Self.willSleep { lock("the Mac went to sleep") }
    }

    static func currentSession() -> [String: Any]? { CGSessionCopyCurrentDictionary() as? [String: Any] }

    static func reasonToLock(session: [String: Any]?) -> String? {
        guard let session else { return "the person logged out" }
        if session["CGSSessionScreenIsLocked"] as? Int == 1 { return "the screen was locked" }
        if session["kCGSSessionOnConsoleKey"] as? Int != 1 { return "another user became active" }
        return nil
    }
}
