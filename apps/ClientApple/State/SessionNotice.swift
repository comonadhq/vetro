import Foundation
import UserNotifications

extension WorkspaceStore {
    var sessionQuestion: UUID? {
        if let card = approvals.inbox.shown, card.phase == .asking { return card.id }
        if let passwordPromptID = screenState.passwordPromptNoticeID { return passwordPromptID }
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
    nonisolated static let identifier = "vetro.session.question"
    nonisolated static let questionIDKey = "vetro.session.questionID"

    private let applyQuestion: @MainActor (UUID?) async -> Void
    private var current: UUID?
    private var changes: Task<Void, Never>?

    init() {
        applyQuestion = SessionNotice.deliver
    }

    init(apply: @escaping @MainActor (Bool) async -> Void) {
        applyQuestion = { question in await apply(question != nil) }
    }

    func show(_ question: UUID?) {
        guard current != question else { return }
        current = question
        let previous = changes
        changes = Task { [weak self] in
            await previous?.value
            guard let self, self.current == question else { return }
            await self.applyQuestion(question)
        }
    }

    static func request(questionID: UUID? = nil) -> UNNotificationRequest {
        let notice = UNMutableNotificationContent()
        notice.body = String(localized: "A Mac needs your answer.")
        notice.sound = .default
        notice.categoryIdentifier = CloudAlert.notificationCategoryID
        if let questionID {
            notice.userInfo = [questionIDKey: questionID.uuidString]
        }
        return UNNotificationRequest(identifier: identifier, content: notice, trigger: nil)
    }

    nonisolated static func questionID(from content: UNNotificationContent) -> UUID? {
        (content.userInfo[questionIDKey] as? String).flatMap(UUID.init)
    }

    private static func deliver(_ question: UUID?) async {
        let center = UNUserNotificationCenter.current()
        center.removePendingNotificationRequests(withIdentifiers: [identifier])
        center.removeDeliveredNotifications(withIdentifiers: [identifier])
        guard let question else { return }
        do {
            try await center.add(request(questionID: question))
        } catch {
            return
        }
    }
}
