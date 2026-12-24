import Foundation
@testable import VetroHost

@MainActor
final class FakeHostPasteboard: HostPasteboardAccessing {
    private(set) var changeCount: Int
    private(set) var writeCount = 0
    private(set) var writes: [[ClipboardRepresentation]] = []
    private(set) var reads: [String] = []
    private var items: [[ClipboardRepresentation]] = []
    var isReadable = true
    var beforeRead: (() async -> Void)?

    init(initialText: String? = nil, initialChangeCount: Int = 1) {
        changeCount = initialChangeCount
        if let initialText {
            items = [[Self.text(initialText)]]
        }
    }

    var itemTypes: [[String]] {
        items.map { $0.map(\.type) }
    }

    var text: String? {
        items.joined().first { $0.type == ClipboardTypes.text }.flatMap { String(bytes: $0.data, encoding: .utf8) }
    }

    func read(_ type: String) async -> Data? {
        reads.append(type)
        await beforeRead?()
        return items.joined().first { $0.type == type }?.data
    }

    func writeString(_ text: String) -> Int? {
        writeItem([Self.text(text)])
    }

    func writeItem(_ representations: [ClipboardRepresentation]) -> Int? {
        writeCount += 1
        writes.append(representations)
        items = [representations]
        changeCount += 1
        return changeCount
    }

    func simulateLocalCopy(_ text: String) {
        simulateLocalCopy([Self.text(text)])
    }

    func addType(_ type: String) {
        items.append([ClipboardRepresentation(type: type, data: Data())])
    }

    func addText(_ text: String) {
        items.append([Self.text(text)])
    }

    func simulateLocalCopy(_ item: [ClipboardRepresentation]) {
        items = [item]
        changeCount += 1
    }

    private static func text(_ text: String) -> ClipboardRepresentation {
        ClipboardRepresentation(type: ClipboardTypes.text, data: Data(text.utf8))
    }
}
