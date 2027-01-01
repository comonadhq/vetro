import Foundation

struct PlanWait {
    static let text: LocalizedStringResource = "The App Store checks your plan. Vetro waits for the answer."

    var openReads = 0
    var isLong = false
    var patience = Duration.seconds(3)
    var timer: Task<Void, Never>?
}

func nextPlanRead(before endsAt: Date, now: Date) -> Date {
    let minuteBefore = endsAt.addingTimeInterval(-60)
    return minuteBefore > now ? minuteBefore : endsAt
}

extension WorkspaceStore {
    var isWaitingForPlan: Bool {
        guard planWait.isLong, planAccess == .needsPlan else {
            return false
        }
        return pendingWakeAttempt != nil || pendingConnectAttempt?.hasPlan == false
            || (!start.hasOpened && macAtStart != nil)
    }

    func beginPlanRead() {
        planWait.openReads += 1
        guard planWait.timer == nil else {
            return
        }
        let patience = planWait.patience
        planWait.timer = Task { [weak self] in
            try? await Task.sleep(for: patience)
            if !Task.isCancelled {
                self?.planWait.isLong = true
            }
        }
    }

    func endPlanRead() {
        planWait.openReads -= 1
        guard planWait.openReads == 0 else {
            return
        }
        planWait.timer?.cancel()
        planWait.timer = nil
        planWait.isLong = false
    }
}
