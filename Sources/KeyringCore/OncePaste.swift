import AppKit

/// What can be copied from an app account.
enum Credential: String, Codable { case username, password, code }

/// One value on the clipboard, for one paste. The clipboard first holds only a promise: the value leaves this process when somebody
/// reads it. Use it on the main thread, where macOS asks for the value; only `remove` works on every thread.
final class OncePaste: NSObject, NSPasteboardItemDataProvider {
    /// How long the value stays after the first read. It cannot go at once: for one paste, Chromium reads the clipboard twice, and it
    /// drops the paste if the clipboard changed in between.
    private static let secondsToFinish = 1.0
    /// Apps that keep a clipboard history are asked to leave this out. See nspasteboard.org.
    private static let notForHistory = ["org.nspasteboard.ConcealedType", "org.nspasteboard.TransientType"]

    private let value: SecretBytes, clipboard: NSPasteboard
    private var change = 0

    init(_ value: SecretBytes, on clipboard: NSPasteboard) {
        self.value = value
        self.clipboard = clipboard
    }

    func offer(seconds: Double) throws {
        let item = NSPasteboardItem()
        item.setDataProvider(self, forTypes: [.string])
        for mark in Self.notForHistory { item.setData(Data(), forType: .init(mark)) }
        change = clipboard.prepareForNewContents(with: .currentHostOnly)
        guard clipboard.writeObjects([item]) else { throw KeyringError.internalError }
        remove(after: seconds)
    }

    /// Somebody reads the clipboard. macOS calls this only for the first read.
    func pasteboard(_: NSPasteboard?, item: NSPasteboardItem, provideDataForType type: NSPasteboard.PasteboardType) {
        item.setData(value.data, forType: type)
        remove(after: Self.secondsToFinish)
    }

    private func remove(after seconds: Double) {
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds) { self.remove() }
    }
    /// Leaves the clipboard alone if somebody copied something else since then.
    func remove() {
        if clipboard.changeCount == change { clipboard.clearContents() }
        value.wipe()
    }
}
