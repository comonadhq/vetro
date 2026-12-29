import Foundation
import UserNotifications

extension WorkspaceStore {
    var sessionQuestion: UUID? {
        if let card = approvals.inbox.shown, card.phase == .asking { return card.id }
        return screenState.handoff.id ?? jobs.board.dialog?.id
    }

    func updateSessionNotice(after previous: UUID?) {
        let next = sessionQuestion
        guard previous != next else { return }
        refreshConnectionActivity()
        let mayNotify = alerts.isOn && !isSceneActive && connectionState.isConnected
        sessionNotice?.show(mayNotify ? next : nil)
    }
}

@MainActor
final class SessionNotice {
    private static let identifier = "vetro.session.question"
    private let apply: @MainActor (Bool) async -> Void
    private var current: UUID?
    private var changes: Task<Void, Never>?

    init(apply: @escaping @MainActor (Bool) async -> Void = SessionNotice.deliver) {
        self.apply = apply
    }

    func show(_ question: UUID?) {
        guard current != question else { return }
        current = question
        let previous = changes
        changes = Task { [weak self] in
            await previous?.value
            guard let self, self.current == question else { return }
            await self.apply(question != nil)
        }
    }

    static func request() -> UNNotificationRequest {
        let notice = UNMutableNotificationContent()
        notice.body = String(localized: "A Mac needs your answer.")
        notice.sound = .default
        return UNNotificationRequest(identifier: identifier, content: notice, trigger: nil)
    }

    private static func deliver(_ needed: Bool) async {
        let center = UNUserNotificationCenter.current()
        center.removePendingNotificationRequests(withIdentifiers: [identifier])
        center.removeDeliveredNotifications(withIdentifiers: [identifier])
        guard needed else { return }
        do {
            try await center.add(request())
        } catch {
            return
        }
    }
}
