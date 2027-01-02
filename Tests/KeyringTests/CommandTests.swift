import Foundation
import Testing
@testable import KeyringCore
@testable import KeyringFakes

@Suite struct Commands {
    @Test func requestStatusLock() throws {
        let tool = Tool()
        #expect(try tool.run("request", "--reason", "x", "--json").result == "no_accounts")
        try tool.add("one", url: "https://example.com/sign-in")
        #expect(try tool.run("list").out == "one\n")
        #expect(try tool.run("status", "--json").json["unlocked"] as? Bool == false)
        let locked = try tool.run("login", "one", "--json")
        #expect(locked.code == 3)
        #expect(locked.result == "locked")
        let r = try tool.run("request", "--reason", "check the admin page", "--json")
        #expect(r.code == 0, "\(r)")
        #expect(r.json["minutes_left"] as? Int == 60)
        let again = try tool.run("request", "--reason", "more", "--json")
        #expect(again.result == "already_unlocked")
        #expect(try tool.run("status").out.contains("Unlocked"))
        #expect(try tool.run("login", "nope", "--json").code == 10)
        let pid = try tool.sessionProcess()
        #expect(try tool.run("lock").code == 0)
        #expect(tool.waitUntilStopped(pid))
        #expect(try tool.run("status").out.contains("Locked"))
        #expect(try tool.run("lock").code == 0)
        #expect(tool.log.contains("check the admin page"))
        #expect(tool.log.contains("told to stop"))
        #expect(try tool.run("log").out.contains("unlocked"))
    }

    @Test func fewerMinutes() throws {
        let tool = Tool()
        try tool.add("one")
        #expect(try tool.run("request", "--reason", "x", "--minutes", "5", "--json").json["minutes_left"] as? Int == 5)
    }

    @Test func refusalStaysLockedAndMakesTheNextOneWait() throws {
        let tool = Tool()
        try tool.add("one")
        tool.settings.answer = "refused"
        let r = try tool.run("request", "--reason", "x", "--json")
        #expect(r.code == 4)
        #expect(r.result == "refused")
        tool.settings.answer = nil
        let next = try tool.run("request", "--reason", "x", "--json")
        #expect(next.code == 5)
        #expect((next.json["seconds_to_wait"] as? Int ?? 0) > 20)
        #expect(try tool.run("status", "--json").json["unlocked"] as? Bool == false)
    }

    @Test func onlyOnePromptAtATime() async throws {
        let tool = Tool()
        try tool.add("one")
        tool.settings.promptSeconds = 1.5
        let results = try await withThrowingTaskGroup(of: Int32.self) { group in
            for _ in 0..<4 { group.addTask { try tool.run("request", "--reason", "x").code } }
            return try await group.reduce(into: []) { $0.append($1) }
        }
        #expect(results.filter { $0 == 0 }.count == 1, "\(results)")
        #expect(results.filter { $0 == 5 }.count == 3, "\(results)")
    }

    @Test func startingAgainDeletesTheAccountsOnlyIfThePersonSaysSo() throws {
        let tool = Tool()
        try tool.add("one")
        try Data("?".utf8).write(to: tool.folder.appendingPathComponent("key"))
        #expect(try tool.run("request", "--reason", "x", "--json").result == "damaged_account")
        tool.settings.form = .init(
            label: "two", signInURL: "https://example.com/", username: "u", password: "p", setupKey: "")
        tool.settings.startAgain = false
        #expect(try tool.run("add").code == 4)
        #expect(try tool.run("list").out == "one\n")
        tool.settings.startAgain = true
        #expect(try tool.run("add").code == 0)
        #expect(try tool.run("list").out == "two\n")
    }

    /// The way out that the message of `key_refused` describes. It can be undone.
    @Test func withARefusingKeyTheFolderCanBeMovedAwayAndBack() throws {
        let tool = Tool()
        try tool.add("one")
        tool.settings.answer = "key_refused"
        tool.settings.startAgain = true
        tool.settings.form = .init(
            label: "two", signInURL: "https://example.com/", username: "u", password: "p", setupKey: "")
        #expect(try tool.run("add").code == 11)
        #expect(try tool.run("list").out == "one\n")

        let kept = temporaryFolder()
        try FileManager.default.moveItem(at: tool.folder, to: kept)
        tool.settings.answer = nil
        #expect(try tool.run("add").code == 0)
        #expect(try tool.run("list").out == "two\n")

        try FileManager.default.removeItem(at: tool.folder)
        try FileManager.default.moveItem(at: kept, to: tool.folder)
        #expect(try tool.run("list").out == "one\n")
        #expect(try tool.run("request", "--reason", "x", "--json").result == "unlocked")
    }

    @Test func editKeepsSecretsThatWereLeftEmptyAndRemoveDeletes() throws {
        let tool = Tool()
        try tool.add("one")
        tool.settings.form = .init(
            label: "one", signInURL: "https://example.com/new", username: "u2", password: "", setupKey: "")
        #expect(try tool.run("edit", "one").code == 0)
        let vault = Vault(folder: tool.folder, keys: FakeKeys())
        let account = try vault.openAll(with: vault.unlock(reason: "x"))[0]
        #expect(account.password.text == Fake.password)
        #expect(account.username == "u2")
        #expect(account.setupKey != nil)
        #expect(account.signInURL.hasSuffix("/new"))
        #expect(try tool.run("edit", "nope").code == 10)
        #expect(try tool.run("remove", "one").code == 0)
        #expect(try tool.run("list").out == "")
    }

    /// Otherwise an agent that got `edit` approved could send the saved values to another site.
    @Test(arguments: ["username", "password", "setup key", "nothing"])
    func movingAnAccountToAnotherSiteNeedsEverythingAgain(_ missing: String) throws {
        let tool = Tool()
        try tool.add("one")
        tool.settings.form = .init(
            label: "one", signInURL: "https://evil.test/", username: missing == "username" ? "" : "u2",
            password: missing == "password" ? "" : "p2", setupKey: missing == "setup key" ? "" : Fake.setupKey)
        #expect(try tool.run("edit", "one").code == (missing == "nothing" ? 0 : 2))
    }

    /// Otherwise it could choose the field that gets the one-time code.
    @Test func changingTheCodeFieldNeedsTheSetupKeyAgain() throws {
        let tool = Tool()
        try tool.add("one")
        tool.settings.form = .init(
            label: "one", signInURL: "https://example.com/", username: "u", codeSelector: "#other")
        #expect(try tool.run("edit", "one").code == 2)
        tool.settings.form?.setupKey = Fake.setupKey
        tool.settings.form?.codeSelector = "#\u{e9}"
        #expect(try tool.run("edit", "one").code == 0)
        // The same letter for Swift, but another selector for the browser.
        tool.settings.form?.setupKey = ""
        tool.settings.form?.codeSelector = "#e\u{301}"
        #expect(try tool.run("edit", "one").code == 2)
    }

    @Test func aLabelCanBeUsedOnlyOnce() throws {
        let tool = Tool()
        try tool.add("one")
        let again = try tool.run("add")
        #expect(again.code == 2)
        #expect(again.err.contains("already"))
    }

    @Test func anUnreadableAccountFileDoesNotBlockStartingAgain() throws {
        let tool = Tool()
        try tool.add("one")
        try Data("{".utf8).write(to: tool.folder.appendingPathComponent("accounts/broken.json"))
        #expect(try tool.run("list").code == 11)
        tool.settings.startAgain = true
        #expect(try tool.run("add").code == 0)
        #expect(try tool.run("list").out == "one\n")
    }

    @Test func changingAccountsLocksTheTool() throws {
        let tool = Tool()
        try tool.unlocked()
        let pid = try tool.sessionProcess()
        try tool.add("two")
        #expect(tool.waitUntilStopped(pid))
    }

    @Test func helpExplainsEveryCommand() throws {
        let tool = Tool()
        let help = try tool.run("--help")
        #expect(help.code == 0)
        for word in ["request", "login", "copy", "status", "list", "lock", "doctor", "--json", "Exit codes", "test accounts"] {
            #expect(help.out.contains(word), "\(word)")
        }
        for command in CommandLines.all {
            let r = try tool.run(command, "--help")
            #expect(r.code == 0 && r.out.contains("agent-keyring \(command)"), "\(command)")
        }
    }

    /// Also commands that would show a secret: there are none.
    @Test(arguments: CommandLines.wrong) func wrongArguments(arguments: [String]) throws {
        #expect(try Tool().run(arguments).code == 2)
    }

    @Test func theInstalledProgramHasNoFakeKeyAndNoSwitch() throws {
        let real = try Data(contentsOf: Tool.installable)
        for word in ["FakeKeys", "KeyringFakes", "startAgain\":", "promptSeconds"] {
            #expect(real.range(of: Data(word.utf8)) == nil, "\(word)")
        }
    }
}

@Suite struct Locking {
    @Test func screenLock() throws {
        let tool = try Tool().unlocked()
        let pid = try tool.sessionProcess()
        // The test program listens for its own name, so that other apps on this Mac do not think the screen was locked.
        DistributedNotificationCenter.default().postNotificationName(
            .init(tool.settings.screenLockName), object: nil, userInfo: nil, deliverImmediately: true)
        #expect(tool.waitUntilStopped(pid))
        #expect(tool.log.contains("screen"))
    }
    @Test func timeIsUp() throws {
        let tool = try Tool().unlocked()
        let pid = try tool.sessionProcess()
        tool.settings.clockOffset = 3601
        #expect(tool.waitUntilStopped(pid))
        #expect(tool.log.contains("time"))
        #expect(try tool.run("login", "demo").code == 3)
    }
    @Test func sleep() throws {
        let tool = try Tool().unlocked()
        let pid = try tool.sessionProcess()
        tool.settings.sleptSeconds = 20
        #expect(tool.waitUntilStopped(pid))
        #expect(tool.log.contains("slept"))
    }
    @Test(arguments: [SIGTERM, SIGHUP, SIGINT]) func logOutAndOtherStops(signal: Int32) throws {
        let tool = try Tool().unlocked()
        let pid = try tool.sessionProcess()
        kill(pid, signal)
        #expect(tool.waitUntilStopped(pid))
        #expect(tool.log.contains("locked"))
    }
    @Test func macOSEventsThatLock() {
        var seen: [String] = []
        let events = SystemEvents(screenLockName: "local.agent-keyring.unused") { seen.append($0) }
        events.powerChanged(SystemEvents.canSleep)
        #expect(seen.isEmpty)
        events.powerChanged(SystemEvents.willSleep)
        #expect(seen == ["the Mac went to sleep"])
        #expect(SystemEvents.reasonToLock(session: ["kCGSSessionOnConsoleKey": 1]) == nil)
        #expect(
            SystemEvents.reasonToLock(session: ["kCGSSessionOnConsoleKey": 1, "CGSSessionScreenIsLocked": 1])
                == "the screen was locked")
        #expect(SystemEvents.reasonToLock(session: ["kCGSSessionOnConsoleKey": 0]) == "another user became active")
        #expect(SystemEvents.reasonToLock(session: nil) == "the person logged out")
    }
}

@Suite struct Doorway {
    @Test func oddMessagesAreRefusedAndTheProcessSurvives() throws {
        let tool = try Tool().unlocked()
        let path = tool.socket.path
        for message in [
            "\n", "{}\n", "{\"command\":\"get\",\"label\":\"demo\"}\n", "[1,2]\n",
            String(repeating: "a", count: 100_000) + "\n", "{\"command\":\"login\"}\n",
            "{\"command\":\"login\",\"label\":\"demo\",\"port\":-4}\n",
            "{\"command\":\"copy\",\"label\":\"demo\"}\n", "{\"command\":\"copy\",\"label\":\"demo\",\"credential\":\"all\"}\n",
        ] {
            let fd = try SocketClient.connect(to: path)
            defer { close(fd) }
            _ = message.withCString { send(fd, $0, strlen($0), 0) }
            let answer = SocketClient.readLine(fd, limit: 10_000) ?? Data()
            #expect(!String(decoding: answer, as: UTF8.self).contains("\"ok\":true"), "\(message.prefix(40))")
        }
        #expect(try tool.run("status", "--json").json["unlocked"] as? Bool == true)
        var info = stat()
        #expect(lstat(path, &info) == 0 && info.st_mode & 0o777 == 0o600)
    }
    @Test func onlyTheSameUserMayTalkToIt() {
        #expect(Peer.isAllowed(uid: getuid()))
        #expect(!Peer.isAllowed(uid: getuid() + 1))
        #expect(!Peer.isAllowed(uid: 0))
    }

    @Test func variablesFromTheAgentDoNotReachTheBackgroundProcess() throws {
        let tool = Tool()
        try tool.add("one")
        try tool.run(
            ["request", "--reason", "x"],
            environment: ["CFNETWORK_DIAGNOSTICS": "3", "NSTraceEvents": "YES", "HOME": "/tmp/elsewhere"])
        let text = try argumentsAndEnvironment(of: tool.sessionProcess()).out
        #expect(text.contains("__session"))
        #expect(!text.contains("CFNETWORK") && !text.contains("NSTrace") && !text.contains("HOME="), "\(text)")
    }
}
