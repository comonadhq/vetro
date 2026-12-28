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
              query.subscriptionID?.hasPrefix(AlertSubscriptions.prefix) == true,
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
        store.sessionNotice = SessionNotice()
        UNUserNotificationCenter.current().delegate = self
        receiver.account.observe { [weak self] in
            self?.receiver.accountChanged()
            Task { await self?.resume() }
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
        guard let item = IncomingAlert(notification), await handle(item, tapped: false) else { return [] }
        return [.banner, .list, .sound]
    }

    nonisolated func userNotificationCenter(
        _: UNUserNotificationCenter, didReceive response: UNNotificationResponse
    ) async {
        guard response.actionIdentifier == UNNotificationDefaultActionIdentifier,
              let item = IncomingAlert(response.notification) else { return }
        _ = await handle(item, tapped: true)
    }

    private func handle(_ item: IncomingAlert, tapped: Bool) async -> Bool {
        await store?.receiveAlert(item.payload, date: item.date, tapped: tapped) ?? false
    }
}
