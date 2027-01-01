import CloudKit
import Foundation
import NetworkAdapters
import UIKit
import UserNotifications

@MainActor
final class CloudAlertReceiver: ApprovalAlertReceiving {
    private static let ownerKey = "uk.co.comonad.vetro.alertOwner"
    private static let cleanupKey = "uk.co.comonad.vetro.removeSubscriptions"

    let account = CloudAlertAccount()
    var isAsking: @MainActor (Bool) -> Void = { _ in }
    private let owner: UUID
    private var previous: Task<AlertPermission, Never>?
    private let defaults: UserDefaults
    private var lastSync: (addresses: Set<Data>, time: ContinuousClock.Instant)?
    private var revision = 0

    var route: AlertRoute { account.route }

    init(defaults: UserDefaults) {
        self.defaults = defaults
        owner = defaults.string(forKey: Self.ownerKey).flatMap(UUID.init(uuidString:)) ?? UUID()
        defaults.set(owner.uuidString, forKey: Self.ownerKey)
    }

    func turnOn(addresses: [Data]) async -> AlertPermission {
        await reconcile(addresses)
    }

    func turnOff() async {
        lastSync = nil
        defaults.set(true, forKey: Self.cleanupKey)
        AlertRegistration.shared.reset()
        UIApplication.shared.unregisterForRemoteNotifications()
        _ = await reconcile(nil)
    }

    func accountChanged() {
        revision += 1
        lastSync = nil
        AlertRegistration.shared.reset()
    }

    func resume(_ store: WorkspaceStore) async {
        if account.route != .ready { await account.check() }
        guard account.route == .ready else { return }
        if store.alerts.isOn || store.alerts.isWanted {
            if !store.alerts.hasLoadedPairings { await store.loadPairedHosts() }
            guard store.alerts.hasLoadedPairings, store.alerts.isOn || store.alerts.isWanted else { return }
            await store.setAlerts(true)
        } else if defaults.bool(forKey: Self.cleanupKey) {
            await turnOff()
        }
    }

    private func reconcile(_ addresses: [Data]?) async -> AlertPermission {
        revision += 1
        let generation = revision
        let earlier = previous
        let task = Task {
            _ = await earlier?.value
            return await self.replaceSubscriptions(addresses, generation: generation)
        }
        previous = task
        return await task.value
    }

    private func replaceSubscriptions(_ addresses: [Data]?, generation: Int) async -> AlertPermission {
        guard generation == revision, route == .ready else { return .unavailable }
        do {
            if let addresses {
                let center = UNUserNotificationCenter.current()
                let granted = try await ask(center)
                guard generation == revision, route == .ready else { return .unavailable }
                guard granted else {
                    lastSync = nil
                    AlertRegistration.shared.reset()
                    UIApplication.shared.unregisterForRemoteNotifications()
                    defaults.set(true, forKey: Self.cleanupKey)
                    return .denied
                }
                guard await AlertRegistration.shared.register(), generation == revision, route == .ready else {
                    return .unavailable
                }
                if let lastSync, lastSync.addresses == Set(addresses),
                   lastSync.time.duration(to: .now) < .seconds(300) {
                    return .allowed
                }
            }
            guard generation == revision, route == .ready, try await updateDatabase(
                addresses ?? [],
                generation: generation
            ) else { return .unavailable }
            defaults.removeObject(forKey: Self.cleanupKey)
            lastSync = addresses.map { (Set($0), .now) }
            return .allowed
        } catch {
            lastSync = nil
            return .unavailable
        }
    }

    private func ask(_ center: UNUserNotificationCenter) async throws -> Bool {
        await isAsking(center.notificationSettings().authorizationStatus == .notDetermined)
        defer { isAsking(false) }
        return try await center.requestAuthorization(options: [.alert, .sound])
    }

    private func updateDatabase(_ addresses: [Data], generation: Int) async throws -> Bool {
        let database = account.database
        let subscriptions = try await database.allSubscriptions()
        guard generation == revision, route == .ready else { return false }
        let ids = subscriptions.map(\.subscriptionID)
        let changes = AlertSubscriptions(owner: owner, addresses: addresses, existing: ids)
        if !changes.add.isEmpty || !changes.remove.isEmpty {
            lastSync = nil
            let result = try await database.modifySubscriptions(
                saving: changes.add, deleting: changes.remove
            )
            for value in result.saveResults.values { _ = try value.get() }
            for value in result.deleteResults.values { _ = try value.get() }
        }
        guard generation == revision, route == .ready else { return false }
        return true
    }
}

struct AlertSubscriptions {
    static let prefix = "vetro.approval.v2."
    static let legacyPrefix = "vetro.approval.v1."
    let add: [CKQuerySubscription]
    let remove: [String]

    init(owner: UUID, addresses: [Data], existing: [String]) {
        let prefix = Self.prefix + owner.uuidString + "."
        let legacy = Self.legacyPrefix + owner.uuidString + "."
        let owned = Set(existing.filter { $0.hasPrefix(prefix) || $0.hasPrefix(legacy) })
        let targets = Set(
            addresses.filter { $0.count == ApprovalAlertSeal.addressByteCount }
                .map { $0.base64EncodedString() }
        )
        let wanted = Set(targets.map { prefix + $0 })
        remove = owned.subtracting(wanted).sorted()
        add = targets.sorted().compactMap { address in
            let id = prefix + address
            guard !owned.contains(id) else { return nil }
            let subscription = CKQuerySubscription(
                recordType: CloudAlert.recordType,
                predicate: NSPredicate(format: "%K == %@", CloudAlert.addressKey, address),
                subscriptionID: id,
                options: .firesOnRecordCreation
            )
            let info = CKSubscription.NotificationInfo()
            info.alertLocalizationKey = CloudAlert.notificationText
            info.soundName = "default"
            info.category = CloudAlert.notificationCategoryID
            info.desiredKeys = [CloudAlert.payloadKey]
            subscription.notificationInfo = info
            return subscription
        }
    }
}
