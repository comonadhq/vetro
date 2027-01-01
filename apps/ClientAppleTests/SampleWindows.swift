import CoreProtocol
import Foundation
@testable import VetroClient

enum SampleWindows {
    private static let apps: [UInt32: (title: String, app: String)] = [
        11: ("Inbox", "Mail"), 12: ("Apple", "Safari"), 13: ("Shopping List", "Notes")
    ]

    static func identity(_ id: UInt32, revision: UInt64) throws -> WindowIdentity {
        try WindowIdentity(windowID: id, ownerPID: 400, catalogRevision: revision)
    }

    static func board(_ ids: [UInt32], on display: UInt32 = 1, revision: UInt64) throws -> WindowBoard {
        try WindowBoard(revision: revision, layout: .none, windows: ids.map { id in
            let names = apps[id] ?? ("Window", "App")
            return try BoardWindow(
                window: WindowDescriptor(
                    identity: identity(id, revision: revision),
                    title: names.title,
                    applicationName: names.app,
                    bundleID: nil,
                    availability: .visible
                ),
                displayID: display
            )
        })
    }
}

struct ScriptedWindows {
    var answer: (@Sendable (UInt64) -> WindowBoardAnswer?)?
    var moves: WindowArrangeOutcome?
    var revision: UInt64 = 4
    var openList: UUID?

    mutating func answer(to message: WindowsMessage) -> WindowsMessage? {
        switch message {
        case let .list(id):
            openList = id
            return answerOpenList()
        case let .arrange(id, _, arrangement):
            if answer != nil, let old = arrangement.windows.first(where: { !isKnown($0) }) {
                return .arranged(requestID: id, .refused(.windowGone, windowID: old.windowID))
            }
            return moves.map { .arranged(requestID: id, $0) }
        case .listed, .arranged, .icons, .icon:
            return nil
        }
    }

    private func isKnown(_ window: WindowIdentity) -> Bool {
        openList == nil && window.catalogRevision == revision
    }

    mutating func answerOpenList() -> WindowsMessage? {
        guard let id = openList, let board = answer?(revision + 1) else {
            return nil
        }
        (openList, revision) = (nil, revision + 1)
        return .listed(requestID: id, board)
    }
}

extension ScriptedDisplayFocusTransport {
    func answerWindows(_ ids: [UInt32], moves: WindowArrangeOutcome? = .done) {
        answerWindows(moves: moves) { revision in
            (try? SampleWindows.board(ids, revision: revision)).map(WindowBoardAnswer.board)
        }
    }

    var windowSteps: [String] {
        sentControlMessages.compactMap { message in
            switch message {
            case .windows(.list): "list"
            case let .windows(.arrange(_, display, .one(window))): "one \(window.key.windowID) on \(display)"
            case let .configureVirtualDisplay(_, request): request == nil ? "display off" : "display"
            case let .selectDisplay(_, display): "show \(display)"
            case .focusWindow: "window alone"
            default: nil
            }
        }
    }
}
