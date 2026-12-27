import CoreProtocol
import Foundation

struct AskPlan: Equatable {
    enum Problem: Error {
        case tooLong, invalid

        var message: LocalizedStringResource {
            switch self {
            case .tooLong: "This request is too long. Use fewer words."
            case .invalid: "Use up to five steps. Check the quotes and give each step a name."
            }
        }
    }

    private static let maximum = 5
    private static let closing: [Character: Character] = [
        "“": "”", "„": "“", "«": "»", "「": "」", "『": "』", "\"": "\""
    ]
    private static let connectors: Set<String> = ["then", "dann", "luego", "puis", "poi", "depois", "然后", "次に", "그다음"]

    let steps: [AskText]

    init(_ request: String) throws(Problem) {
        guard request.utf8.count <= Self.maximum * AskWireLimits.maxRequestBytes else { throw .tooLong }
        let words = request.components(separatedBy: .controlCharacters).joined(separator: " ")
        var endQuote: Character?
        var parts = [""]
        var token = ""
        func finishToken() {
            if Self.connectors.contains(token.lowercased()) {
                parts.append("")
            } else {
                parts[parts.count - 1] += token
            }
            token = ""
        }
        for character in words {
            if let closing = endQuote {
                token.append(character)
                if character == closing { endQuote = nil }
            } else if let closing = Self.closing[character] {
                endQuote = closing
                token.append(character)
            } else if character.isWhitespace || character == ";" || character == "；" {
                finishToken()
                if character.isWhitespace {
                    parts[parts.count - 1].append(character)
                } else {
                    parts.append("")
                }
            } else {
                token.append(character)
            }
        }
        finishToken()
        guard endQuote == nil, parts.count <= Self.maximum else { throw .invalid }
        var parsed: [AskText] = []
        for part in parts {
            let step = part.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !step.isEmpty else { throw .invalid }
            guard let text = try? AskText(step) else { throw .tooLong }
            parsed.append(text)
        }
        steps = parsed
    }
}

struct AskContext: Equatable {
    let session: UUID
    let revision: UInt64?
    let lock: UInt64
    let blocks: Int
}

extension WorkspaceStore {
    var askContext: AskContext {
        AskContext(
            session: activeSessionToken,
            revision: displayFocusState.activeOutcome?.surfaceRevision,
            lock: faceIDLockController.lockGeneration,
            blocks: screenState.blockCount
        )
    }

    func continueAsk(after id: UUID?) {
        guard let id, ask.id == id, ask.nextStep != nil, ask.rest.isOver(), !isApprovalPanelOpen else { return }
        guard ask.context == askContext, canAsk, isSceneActive else {
            closeAsk()
            return
        }
        startAskSteps(ask.remaining)
    }

    func discardLaterSteps() {
        if ask.nextStep != nil {
            closeAsk()
        } else {
            ask.remaining = []
        }
    }
}
