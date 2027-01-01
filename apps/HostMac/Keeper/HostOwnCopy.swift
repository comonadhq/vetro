import AppKit

struct HostOwnCopy: Equatable, Sendable {
    let board: String
    let change: Int

    @MainActor
    func clear() {
        let pasteboard = NSPasteboard(name: NSPasteboard.Name(board))
        if pasteboard.changeCount == change {
            pasteboard.clearContents()
        }
    }
}
