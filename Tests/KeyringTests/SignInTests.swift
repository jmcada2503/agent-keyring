import Foundation
import Testing
@testable import KeyringCore
@testable import KeyringFakes

@Suite struct SignInPages {
    struct Attempt {
        let answer: ProgramResult
        let tool: Tool
        let site: TestSite
        let evil: TestSite
        var result: String { answer.result }
        /// What an agent that reads the pages of the site would find in the fields.
        func fieldValues() async throws -> [String] { try await TestBrowser.shared.fieldValues(port: site.port) }
    }
    /// One tool, one site and one login.
    func attempt(
        _ scenario: String, tool: Tool = Tool(), site: TestSite = TestSite(), password: String = Fake.password,
        setupKey: String = Fake.setupKey, codeSelector: String = "", tab: String? = nil
    ) async throws -> Attempt {
        let evil = TestSite()
        site.evilPort = evil.port
        try tool.unlocked(url: site.url(scenario), password: password, setupKey: setupKey, codeSelector: codeSelector)
        if let tab { try await TestBrowser.shared.open(tab) }
        return Attempt(answer: try await tool.login(), tool: tool, site: site, evil: evil)
    }

    @Test(arguments: ["normal", "prompt", "late", "controlled", "slowstep", "autosubmit", "classic"])
    func signsIn(scenario: String) async throws {
        let r = try await attempt(scenario)
        #expect(r.result == "signed_in", "\(r.answer)")
        #expect(r.answer.code == 0)
        #expect(r.site.signedIn == 1)
        #expect(r.site.attempts == 1)
        #expect(r.answer.json["path"] as? String == (scenario == "prompt" ? "/prompt/sign-in" : "/\(scenario)/home"))
        #expect(r.answer.json["origin"] as? String == "http://localhost:\(r.site.port)")
        #expect(!r.answer.out.contains(PageText.token) && !r.answer.out.contains(PageText.heading))
        #expect(!r.site.everything.contains("sign-in?"))
        #expect(r.evil.requests.isEmpty)
    }
    @Test func savedCodeFieldSelector() async throws {
        #expect(try await attempt("customcode", codeSelector: "#pin").result == "signed_in")
        let without = try await attempt("customcode")
        #expect(without.result == "no_code_step", "\(without.answer)")
    }
    @Test func siteThatAsksForNoCode() async throws {
        #expect(try await attempt("nocode", setupKey: "").result == "signed_in")
    }
    @Test func codeAskedButNoKeySaved() async throws {
        #expect(try await attempt("normal", setupKey: "").result == "code_needed")
    }

    @Test func slowServer() async throws {
        let site = TestSite()
        site.delay = 2.5
        #expect(try await attempt("normal", site: site).result == "signed_in")
        #expect(site.attempts == 1)
    }
    @Test func serverSlowerThanTheLimitIsUnclearAndSentOnlyOnce() async throws {
        let site = TestSite()
        site.delay = 11
        let r = try await attempt("normal", site: site)
        #expect(["no_code_step", "unclear"].contains(r.result), "\(r.answer)")
        #expect(r.answer.code == 8)
        #expect(try await TestBrowser.shared.fieldValues(port: site.port).isEmpty)
    }
    @Test func usesTheTabThatIsAlreadyThere() async throws {
        let site = TestSite()
        let r = try await attempt("normal", site: site, tab: site.url("normal"))
        #expect(r.answer.json["ok"] as? Bool == true)
        #expect(
            try await Browser.tabs(TestBrowser.shared.port).filter { $0.url.contains(":\(site.port)/") }.count == 1
        )
    }

    /// Each of these pages must get nothing at all, and no field may keep a value.
    @Test(
        arguments: [
            ("shown", ["no_form"]), ("two", ["ambiguous_form"]), ("frame", ["no_form"]), ("redirect", ["wrong_site"]),
            ("already", ["no_form"]),
            ("getform", ["unsafe_form"]), ("othersite", ["unsafe_form"]), ("lateaction", ["unsafe_form"]),
            ("short", ["page_refused_input"]),
            ("focus", ["page_refused_input"]), ("rewrites", ["page_refused_input"]),
            ("swaps", ["page_changed", "page_refused_input"]),
            ("leaves", ["page_changed", "page_refused_input", "wrong_site", "unclear", "no_code_step"]),
            ("never", ["page_not_ready"]),
        ] as [(String, [String])])
    func refuses(scenario: String, expected: [String]) async throws {
        let r = try await attempt(scenario)
        #expect(expected.contains(r.result), "\(r.answer)")
        #expect(r.answer.code == 8)
        // "leaves" starts to move away while typing; the saved site itself may still get the form, another site never.
        let seen = (scenario == "leaves" ? "" : r.site.everything) + r.evil.everything
        #expect((scenario == "leaves" || r.site.attempts == 0) && r.evil.attempts == 0)
        #expect(!seen.contains("Fk7") && !seen.contains("zoe"), "\(seen)")
        let left =
            try await r.fieldValues() + TestBrowser.shared.fieldValues(port: r.evil.port)
        #expect(left.allSatisfy { $0 == "other" }, "\(left)")
    }

    @Test(arguments: ["localhost.evil.test", "127.0.0.1", "localhost.test"])
    func aLookAlikeTabIsNeverUsed(host: String) async throws {
        let site = TestSite()
        let fake = TestSite()
        try await TestBrowser.shared.open(site.url("normal", host: host))
        try await TestBrowser.shared.open(fake.url("normal"))  // another name, another port
        let r = try await attempt("normal", site: site)
        #expect(r.answer.json["origin"] as? String == "http://localhost:\(site.port)")
        #expect(fake.attempts == 0)
        #expect(try await TestBrowser.shared.fieldValues(port: fake.port).isEmpty)
    }

    @Test(arguments: ["normal", "classic"]) func wrongPasswordStopsAfterTwoTries(scenario: String) async throws {
        let r = try await attempt(scenario, password: "wrong-one")
        #expect(r.result == "rejected_password", "\(r.answer)")
        #expect(r.answer.code == 6)
        #expect(try await r.fieldValues().isEmpty)
        // The same tab still shows the old error text.
        #expect(try await r.tool.login().result == "rejected_password")
        let third = try await r.tool.login()
        #expect(third.result == "too_many_failures")
        #expect(third.code == 7)
        #expect(r.site.attempts == 2)
        try r.tool.run("lock")
        try r.tool.run("request", "--reason", "again")
        #expect(try await r.tool.login().result == "rejected_password")
    }
    @Test func wrongCode() async throws {
        let r = try await attempt("normal", setupKey: "GEZDGNBVGY3TQOJQGEZDGNBVGY3TQOJQ")
        #expect(r.result == "rejected_code", "\(r.answer)")
        #expect(r.answer.code == 6)
        #expect(try await r.fieldValues().isEmpty)
    }
    @Test(.timeLimit(.minutes(2))) func twoSignInsNeverSendTheSameCode() async throws {
        let r = try await attempt("normal")
        #expect(r.answer.json["ok"] as? Bool == true)
        try r.tool.run("lock")
        try r.tool.run("request", "--reason", "again")
        #expect(try await r.tool.login().result == "signed_in")
        #expect(r.site.usedCodes.count == 2)
    }
    @Test func lockingInTheMiddleLeavesNothingInTheFields() async throws {
        let site = TestSite()
        site.delay = 15  // longer than this test, so the page itself changes nothing
        let tool = Tool()
        async let result = attempt("normal", tool: tool, site: site)
        for _ in 0..<200 where !site.everything.contains("/api/password") { try await Task.sleep(for: .milliseconds(50)) }
        #expect(try await TestBrowser.shared.fieldValues(port: site.port).contains(Fake.password))
        kill(try tool.sessionProcess(), SIGKILL)
        #expect(try await result.answer.json["ok"] as? Bool == false)
        try await Task.sleep(for: .seconds(4))
        #expect(try await TestBrowser.shared.fieldValues(port: site.port).isEmpty)
    }
    @Test func noBrowser() async throws {
        let tool = try Tool().unlocked()
        let r = try tool.run("login", "demo", "--port", "1", "--json")
        #expect(r.code == 9)
        #expect(r.result == "browser_unreachable")
    }
}
