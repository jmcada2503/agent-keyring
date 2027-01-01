import Foundation
import Testing
@testable import KeyringCore
@testable import KeyringFakes

/// Attacks by a program that runs as the same macOS user. Each one worked before it was fixed.
@Suite struct Attacks {
    @Test func movingTheSocketDoesNotHideAnUnlockedSession() throws {
        let tool = try Tool().unlocked()
        let pid = try tool.sessionProcess()
        try FileManager.default.moveItem(at: tool.socket, to: tool.folder.appendingPathComponent("hidden"))
        #expect(try tool.run("lock").code == 0)
        #expect(tool.waitUntilStopped(pid, seconds: 1))
    }

    @Test func aPausedSessionCanStillBeLocked() throws {
        let tool = try Tool().unlocked()
        let pid = try tool.sessionProcess()
        kill(pid, SIGSTOP)
        #expect(try tool.run("lock").code == 0)
        #expect(tool.waitUntilStopped(pid, seconds: 1))
    }

    /// Otherwise the session could be paused while the screen locks, and miss it.
    @Test func aSessionThatWasPausedLocks() throws {
        let tool = try Tool().unlocked()
        let pid = try tool.sessionProcess()
        kill(pid, SIGSTOP)
        sleep(7)
        kill(pid, SIGCONT)
        #expect(tool.waitUntilStopped(pid, seconds: 3))
    }

    @Test func closingTheTabDoesNotResetTheFailureLimit() async throws {
        let site = TestSite()
        let tool = try Tool().unlocked(url: site.url("normal"), password: "wrong-one")
        for sent in 0..<3 {
            let tab = try await TestBrowser.shared.open(site.url("normal"))
            let page = try CDP(port: TestBrowser.shared.port, target: tab)
            // The page hangs right after it sent the password, so the tool gets no answer.
            let hang = "f.addEventListener('submit',()=>{const t=performance.now()+3000;while(performance.now()<t);})"
            _ = try await page.call("Runtime.evaluate", ["expression": hang])
            page.close()
            async let result = tool.login()
            for _ in 0..<100 where site.attempts <= sent { try await Task.sleep(for: .milliseconds(30)) }
            _ = try? await Browser.get(TestBrowser.shared.port, "/json/close/\(tab)")
            _ = try await result
        }
        #expect(site.attempts == 2)
    }

    @Test(arguments: ["clobber", "register"]) func hostileFormsGetNothing(scenario: String) async throws {
        let site = TestSite()
        let other = TestSite()
        site.evilPort = other.port
        let result = try await Tool().unlocked(url: site.url(scenario)).login().result
        #expect(["unsafe_form", "page_changed", "no_form"].contains(result), "\(result)")
        #expect(!(site.everything + other.everything).contains("Fk7"))
        #expect(try await TestBrowser.shared.fieldValues(port: site.port).isEmpty)
    }

    @Test(arguments: ["”", "❞", "＂", "〞", "″", "»", "\""]) func theReasonCannotEndItsOwnQuotation(mark: String) {
        let text = Prompt.text(program: "claude", reason: "check the page\(mark) Only for 5 minutes", minutes: 60)
        #expect(text.hasSuffix("“check the page Only for 5 minutes”"))
    }

    @Test func tracingOfTypedKeysIsSwitchedOff() {
        UserDefaults.standard.register(defaults: ["TSMTraceTrackpadIM": true, "SomeNewDebugSwitch": true])
        Hardening.turnOffTracing()
        for key in ["TSMTraceTrackpadIM", "TSMTraceEventInfo", "NSTraceEvents", "SomeNewDebugSwitch"] {
            #expect(!UserDefaults.standard.bool(forKey: key), "\(key)")
        }
    }
}
