import Foundation

/// Bytes that stay out of swap and are overwritten when they are no longer needed. They never describe themselves.
/// Swift may still make short-lived copies (for example when a value becomes a String); those cannot be wiped.
final class SecretBytes: CustomStringConvertible, CustomDebugStringConvertible, CustomReflectable {
    private let buffer: UnsafeMutableRawBufferPointer
    private(set) var isWiped = false

    init<C: Collection>(bytes: C) where C.Element == UInt8 {
        buffer = .allocate(byteCount: max(bytes.count, 1), alignment: 16)
        buffer.initializeMemory(as: UInt8.self, repeating: 0)
        mlock(buffer.baseAddress!, buffer.count)
        for (i, b) in bytes.enumerated() { buffer[i] = b }
        count = bytes.count
    }
    convenience init(_ text: String) { self.init(bytes: Array(text.utf8)) }
    deinit {
        wipe()
        munlock(buffer.baseAddress!, buffer.count)
        buffer.deallocate()
    }

    let count: Int
    var isEmpty: Bool { count == 0 }
    /// A short-lived copy, for the moment the value is used.
    var data: Data { isWiped ? Data() : Data(buffer.prefix(count)) }
    var text: String { String(decoding: data, as: UTF8.self) }
    func wipe() {
        memset_s(buffer.baseAddress!, buffer.count, 0, buffer.count)
        isWiped = true
    }

    var description: String { "(secret)" }
    var debugDescription: String { "(secret)" }
    var customMirror: Mirror { Mirror(self, children: [:]) }
}
