import CoreProtocol
import Foundation

struct AskContext: Equatable {
    let session: UUID
    let revision: UInt64?
    let lock: UInt64
    let blocks: Int

    func isSameVisit(as other: Self) -> Bool {
        session == other.session && lock == other.lock
    }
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
