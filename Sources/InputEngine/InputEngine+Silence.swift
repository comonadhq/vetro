import Foundation

public extension InputEngine {
    func keepHeldButtons(forSession sessionID: UUID) {
        guard activeSessionID == sessionID, !tracker.heldMouseButtons.isEmpty else {
            return
        }
        silenceWatch?.cancel()
        silenceWatch = Task { [silenceLimit] in
            guard await (try? Task.sleep(for: silenceLimit)) != nil else {
                return
            }
            releaseAfterSilence(of: sessionID)
        }
    }

    private func releaseAfterSilence(of sessionID: UUID) {
        if activeSessionID == sessionID, !tracker.heldMouseButtons.isEmpty {
            releaseAllInputs(reason: .clientSilent)
        }
    }
}
