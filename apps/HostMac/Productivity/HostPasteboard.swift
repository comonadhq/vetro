import AppKit
import Foundation

@MainActor
protocol HostPasteboardAccessing: AnyObject {
    var changeCount: Int { get }
    func readString() -> String?
    func writeString(_ text: String) -> Int?
}

@MainActor
final class SystemHostPasteboard: HostPasteboardAccessing {
    private let pasteboard: NSPasteboard

    init(pasteboard: NSPasteboard = .general) {
        self.pasteboard = pasteboard
    }

    var changeCount: Int {
        pasteboard.changeCount
    }

    func readString() -> String? {
        pasteboard.string(forType: .string)
    }

    func writeString(_ text: String) -> Int? {
        pasteboard.clearContents()
        guard pasteboard.setString(text, forType: .string) else {
            return nil
        }
        return pasteboard.changeCount
    }
}
