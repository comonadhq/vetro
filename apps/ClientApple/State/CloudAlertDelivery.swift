import CloudKit
import Foundation
import UIKit
import UserNotifications

private struct IncomingAlert: Sendable {
    let payload: Data
    let date: Date

    init?(_ notification: UNNotification) {
        guard let query = CKNotification(
                  fromRemoteNotificationDictionary: notification.request.content.userInfo
              ) as? CKQueryNotification,
              query.containerIdentifier == CloudAlert.containerID,
              query.databaseScope == .private,
              query.queryNotificationReason == .recordCreated,
              let subscriptionID = query.subscriptionID,
              subscriptionID.hasPrefix(AlertSubscriptions.prefix)
              || subscriptionID.hasPrefix(AlertSubscriptions.legacyPrefix),
              let value = query.recordFields?[CloudAlert.payloadKey] as? String,
              let payload = CloudAlert.payload(value)
        else { return nil }
        self.payload = payload
        date = notification.date
    }
}

@MainActor
final class CloudAlertDelivery: NSObject, UNUserNotificationCenterDelegate {
    private weak var store: WorkspaceStore?
    private let receiver = CloudAlertReceiver(defaults: .standard)

    init(store: WorkspaceStore) {
        self.store = store
        super.init()
        store.alerts.receiver = receiver
        receiver.isAsking = { [weak store] in store?.alerts.isAsking = $0 }
        store.sessionNotice = SessionNotice()
        let center = UNUserNotificationCenter.current()
        center.setNotificationCategories(Self.makeNotificationCategories())
        center.delegate = self
        receiver.account.observe { [weak self] in
            self?.receiver.accountChanged()
            Task { await self?.resume() }
        }
    }

    static func makeNotificationCategories() -> Set<UNNotificationCategory> {
        let allow = UNNotificationAction(
            identifier: CloudAlert.allowActionID,
            title: String(localized: "Allow"),
            options: [.foreground, .authenticationRequired]
        )
        let deny = UNNotificationAction(
            identifier: CloudAlert.denyActionID,
            title: String(localized: "Don’t Allow"),
            options: [.foreground, .destructive, .authenticationRequired]
        )
        let showMac = UNNotificationAction(
            identifier: CloudAlert.showMacActionID,
            title: String(localized: "Show Mac"),
            options: [.foreground]
        )
        let category = UNNotificationCategory(
            identifier: CloudAlert.notificationCategoryID,
            actions: [allow, deny, showMac],
            intentIdentifiers: [],
            options: []
        )
        return [category]
    }

    nonisolated static func alertAction(for actionIdentifier: String) -> AlertAction? {
        switch actionIdentifier {
        case UNNotificationDefaultActionIdentifier, CloudAlert.showMacActionID:
            .open
        case CloudAlert.allowActionID:
            .allow
        case CloudAlert.denyActionID:
            .deny
        default:
            nil
        }
    }

    func resume() async {
        guard let store else { return }
        async let delivered = Self.delivered()
        await receiver.resume(store)
        guard store.alerts.isOn else { return }
        for item in await delivered {
            _ = await store.receiveAlert(item.payload, date: item.date, tapped: false)
        }
    }

    @concurrent
    private static func delivered() async -> [IncomingAlert] {
        await UNUserNotificationCenter.current().deliveredNotifications().compactMap(IncomingAlert.init)
    }

    nonisolated func userNotificationCenter(
        _: UNUserNotificationCenter, willPresent notification: UNNotification
    ) async -> UNNotificationPresentationOptions {
        guard let item = IncomingAlert(notification),
              await handle(item, tapped: false, action: .open) else { return [] }
        return [.banner, .list, .sound]
    }

    nonisolated func userNotificationCenter(
        _: UNUserNotificationCenter, didReceive response: UNNotificationResponse
    ) async {
        guard let action = Self.alertAction(for: response.actionIdentifier) else { return }
        if let item = IncomingAlert(response.notification) {
            _ = await handle(item, tapped: true, action: action)
            return
        }
        if response.notification.request.identifier == SessionNotice.identifier {
            let questionID = SessionNotice.questionID(from: response.notification.request.content)
            await handleLocalSessionNotice(action, questionID: questionID)
        }
    }

    private func handle(_ item: IncomingAlert, tapped: Bool, action: AlertAction) async -> Bool {
        await store?.receiveAlert(item.payload, date: item.date, tapped: tapped, action: action) ?? false
    }

    private func handleLocalSessionNotice(_ action: AlertAction, questionID: UUID?) async {
        store?.handleLocalSessionNoticeAction(action, questionID: questionID)
    }
}
