// TESTS ONLY. Never install this program: it opens its own test folder without a fingerprint.
import Foundation
@testable import KeyringCore
@testable import KeyringFakes

App.prepareProcess()
let arguments = Array(CommandLine.arguments.dropFirst())
guard arguments.count >= 2, arguments[0] == "--config" else { exit(64) }
exit(App(FakeSettings.environment(config: URL(fileURLWithPath: arguments[1]))).run(Array(arguments.dropFirst(2))))
