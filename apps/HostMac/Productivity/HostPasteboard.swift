import AppKit
import Foundation

struct ClipboardRepresentation: Equatable, Sendable {
    let type: String
    let data: Data
}

@MainActor
protocol HostPasteboardAccessing: AnyObject {
    var changeCount: Int { get }
    var isReadable: Bool { get }
    var itemTypes: [[String]] { get }
    func read(_ type: String) async -> Data?
    func writeString(_ text: String) -> Int?
    func writeItem(_ representations: [ClipboardRepresentation]) -> Int?
}

@MainActor
final class SystemHostPasteboard: HostPasteboardAccessing {
    private static let readQueue = DispatchQueue(label: "uk.co.comonad.vetro.host.clipboard-read", qos: .utility)

    private let pasteboard: NSPasteboard

    init(pasteboard: NSPasteboard = .general) {
        self.pasteboard = pasteboard
    }

    var changeCount: Int {
        pasteboard.changeCount
    }

    var isReadable: Bool {
        switch pasteboard.accessBehavior {
        case .ask, .alwaysDeny: false
        default: true
        }
    }

    var itemTypes: [[String]] {
        let marks = (pasteboard.types ?? []).map(\.rawValue).filter(ClipboardTypes.privateMarks.contains)
        return (pasteboard.pasteboardItems ?? []).map { $0.types.map(\.rawValue) } + [marks]
    }

    func read(_ type: String) async -> Data? {
        let name = pasteboard.name
        return await withCheckedContinuation { continuation in
            Self.readQueue.async {
                let pasteboard = NSPasteboard(name: name)
                continuation.resume(returning: pasteboard.data(forType: NSPasteboard.PasteboardType(type)))
            }
        }
    }

    func writeString(_ text: String) -> Int? {
        writeItem([ClipboardRepresentation(type: ClipboardTypes.text, data: Data(text.utf8))])
    }

    func writeItem(_ representations: [ClipboardRepresentation]) -> Int? {
        let item = NSPasteboardItem()
        for representation in representations {
            item.setData(representation.data, forType: NSPasteboard.PasteboardType(representation.type))
        }
        pasteboard.prepareForNewContents(with: .currentHostOnly)
        return pasteboard.writeObjects([item]) ? pasteboard.changeCount : nil
    }
}
