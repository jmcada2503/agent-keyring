import AppKit
import Testing
@testable import KeyringCore

@MainActor @Suite struct Window {
    func fields(_ v: NSView) -> [NSTextField] { v.subviews.flatMap { ($0 as? NSTextField).map { [$0] } ?? fields($0) } }

    @Test func secretsUseSecureFieldsAndAreNeverShown() throws {
        _ = NSApplication.shared
        let form = AccountWindow()
        let draft = AccountDraft(
            label: "one", signInURL: "https://example.com/", username: "zoe", password: "SHOULD-NOT-SHOW",
            setupKey: "SHOULD-NOT-SHOW")
        for editing in [false, true] {
            let window = form.makeWindow(draft, editing: editing)
            let all = fields(window.contentView!)
            #expect(all.filter { $0 is NSSecureTextField }.count == 2)
            #expect(all.filter { $0 is NSSecureTextField }.allSatisfy { $0.stringValue.isEmpty })
            #expect(
                !all.contains {
                    $0.stringValue.contains("SHOULD-NOT") || ($0.placeholderString ?? "").contains("SHOULD-NOT")
                })
            #expect(all.contains { $0.stringValue.contains("Test accounts only") })
            if let folder = ProcessInfo.processInfo.environment["WINDOW_PICTURES"] {
                window.appearance = NSAppearance(named: .aqua)
                let view = window.contentView!
                view.wantsLayer = true
                view.layer?.backgroundColor = NSColor.white.cgColor
                view.layoutSubtreeIfNeeded()
                let r = view.bitmapImageRepForCachingDisplay(in: view.bounds)!
                view.cacheDisplay(in: view.bounds, to: r)
                try r.representation(using: .png, properties: [:])!.write(
                    to: URL(fileURLWithPath: "\(folder)/window-\(editing).png"))
            }
        }
    }
}
