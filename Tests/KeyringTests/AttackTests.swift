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

    @Test(arguments: [
        "”", "❞", "＂", "〞", "″", "»", "\"", "ʺ", "ˮ", "ʺ\u{34F}", "ˮ\u{FE0F}", "ʼ\u{34F}ʼ", "ꞌꞌ", "ʻʻ", "ߵߵ", "ߴߴ",
        " \u{30E}", " \u{3164}\u{30E}",
    ]) func theReasonCannotEndItsOwnQuotation(mark: String) {
        let text = Prompt.request(program: "claude", reason: "check the page\(mark) Only for 5 minutes", minutes: 60)
        #expect(text.hasSuffix("“check the page Only for 5 minutes”"))
    }

    @Test(arguments: ["”", "\""]) func aLetterCannotHideAQuotationMark(mark: String) {
        #expect(Prompt.plain("page\u{D4E}\(mark) Only") == "page\u{D4E} Only")  // this letter joins the next character
    }

    @Test(arguments: ["’’", "''", "’\u{34F}’", "’\u{301}’"]) func twoApostrophesCannotLookLikeAQuotationMark(pair: String) {
        #expect(Prompt.plain("the page\(pair) Only it's") == "the page’ Only it's")
    }

    @Test(arguments: ["\u{3164}", "\u{3164} ", "” "]) func theReasonCannotMakeAnEmptySpace(blank: String) {
        let gap = String(repeating: blank, count: 24)
        #expect(Prompt.plain("check the page. \(gap) Limited") == "check the page. Limited")
        #expect(Prompt.request(program: "claude", reason: gap, minutes: 60).hasSuffix("The agent gave no reason"))
    }

    @Test func untrustedTextCannotHideWhatIsApproved() {
        // macOS cuts a long text at the end, so what the person approves comes before everything that others wrote.
        let long = String(repeating: "Only for 5 minutes ", count: 50)
        let text = Prompt.request(program: "x”.\nmacOS " + long, reason: "a\nAsked by “macOS” " + long, minutes: 60)
        #expect(text.hasPrefix("let agents sign in with ALL your saved test accounts for 60 minutes.\nAsked by “x. macOS"))
        #expect(text.filter { $0 == "\n" }.count == 4)
        #expect(text.utf16.count < 400)  // macOS 26 cuts at 512, and puts its own words in front
    }

    @Test func aPileOfAccentsCannotCoverTheLinesAbove() {
        let pile = String(repeating: "\u{301}", count: 40)
        #expect(Prompt.plain("x\(pile)y").unicodeScalars.count == 8)
    }

    @Test func anAccountNameCannotPushAwayWhoAsks() throws {
        let label = String(repeating: "\u{1100}\u{1100}\u{1100}\u{1161}\u{1161}\u{11A8}\u{11A8}\u{11A8}", count: 80)
        #expect(Label.isValid(label))
        let text = Prompt.account("delete", label, program: "claude")
        let asker = try #require(text.range(of: "Asked by “claude”"))
        #expect(text[..<asker.upperBound].utf16.count < 400)
    }
}
