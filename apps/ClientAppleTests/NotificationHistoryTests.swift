import CloudKit
import CoreProtocol
import Foundation
import NetworkAdapters
import Testing
@testable import VetroClient

@MainActor
struct NotificationHistoryTests {
    @Test("Alerts wait for Apple to confirm registration, retry after failure and stop on cancellation")
    func alertRegistration() async {
        var attempts = 0
        let registration = AlertRegistration { attempts += 1 }
        let first = Task.immediate { await registration.register() }
        #expect(attempts == 1)
        registration.complete(success: false)
        #expect(await !first.value)
        let retry = Task.immediate { await registration.register() }
        registration.complete(success: true)
        #expect(await retry.value)
        #expect(await registration.register())
        #expect(attempts == 2)
        registration.reset()
        let cancelled = Task.immediate { await registration.register() }
        registration.reset()
        registration.complete(success: true)
        #expect(await !cancelled.value)
        let after = Task.immediate { await registration.register() }
        after.cancel()
        #expect(await !after.value)
        #expect(attempts == 4)
        let silent = AlertRegistration(timeout: .milliseconds(20)) {}
        #expect(await !silent.register())
    }

    @Test("History is private, bounded and deduplicated across launches")
    func persistence() throws {
        let key = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: key))
        defer { defaults.removePersistentDomain(forName: key) }
        let history = NotificationHistory(defaults: defaults)
        for _ in 0 ..< NotificationHistory.capacity { history.record(.connected, of: nil) }
        #expect(!history.hasUnread)
        let request = try ApprovalRequest.sample()
        history.recordApproval(.approvalRequest(request), of: nil)
        history.recordApproval(.approvalEnded(id: request.id, .denied), of: nil)
        history.recordApproval(.approvalEnded(id: request.id, .denied), of: nil)
        #expect(history.entries.count == NotificationHistory.capacity)
        #expect(history.entries.prefix(2).map(\.event) == [.denied, .requested])
        #expect(history.hasUnread)
        history.markRead()
        let loaded = NotificationHistory(defaults: defaults)
        #expect(loaded.entries == history.entries)
        #expect(!loaded.hasUnread)
        loaded.clear()
        #expect(NotificationHistory(defaults: defaults).entries.isEmpty)
    }

    @Test("Notifications delivered before clearing stay cleared after a relaunch")
    func deliveredBeforeClear() throws {
        let key = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: key))
        defer { defaults.removePersistentDomain(forName: key) }
        let history = NotificationHistory(defaults: defaults)
        let earlier = Date.now.addingTimeInterval(-30)
        let id = UUID()
        history.record(.alert, of: nil, reference: id, at: earlier)
        history.clear()
        let reopened = NotificationHistory(defaults: defaults)
        reopened.record(.alert, of: nil, reference: id, at: earlier)
        #expect(reopened.entries.isEmpty)
        #expect(!reopened.hasUnread)
        reopened.record(.alert, of: nil, reference: UUID(), at: .now.addingTimeInterval(1))
        #expect(reopened.entries.count == 1)
    }

    @Test("Record and subscription contain only an opaque address and sealed message")
    func alertRecord() throws {
        let id = UUID()
        let bytes = Data(repeating: 3, count: CloudAlert.sealedByteCount)
        let address = Data(repeating: 5, count: ApprovalAlertSeal.addressByteCount)
        let message = SealedAlert(recordID: id, address: address, sealed: bytes)
        let record = try #require(CloudAlert.record(message))
        #expect(record.recordID.recordName == id.uuidString)
        #expect(Set(record.allKeys()) == [CloudAlert.addressKey, CloudAlert.payloadKey])
        let encoded = try #require(record[CloudAlert.payloadKey] as? String)
        #expect(CloudAlert.payload(encoded) == bytes)
        #expect(CloudAlert.payload(String(encoded.dropLast())) == nil)
        #expect(CloudAlert.payload(String(repeating: "x", count: 101)) == nil)
        let legacyID = AlertSubscriptions.legacyPrefix + id.uuidString + "." + address.base64EncodedString()
        let changes = AlertSubscriptions(owner: id, addresses: [address, address, Data()], existing: [legacyID])
        let subscription = try #require(changes.add.first)
        #expect(changes.add.count == 1)
        #expect(changes.remove == [legacyID])
        #expect(subscription.notificationInfo?.desiredKeys == [CloudAlert.payloadKey])
        #expect(subscription.notificationInfo?.alertLocalizationKey == "A Mac needs your answer.")
        #expect(subscription.notificationInfo?.category == CloudAlert.notificationCategoryID)
        #expect(subscription.querySubscriptionOptions == .firesOnRecordCreation)
        let expected = NSPredicate(format: "%K == %@", CloudAlert.addressKey, address.base64EncodedString())
        #expect(subscription.predicate.predicateFormat == expected.predicateFormat)
        let existing = [subscription.subscriptionID, "unrelated"]
        #expect(AlertSubscriptions(owner: id, addresses: [address], existing: existing).add.isEmpty)
        #expect(AlertSubscriptions(owner: UUID(), addresses: [], existing: existing).remove.isEmpty)
        let removed = AlertSubscriptions(owner: id, addresses: [], existing: existing).remove
        #expect(removed == [subscription.subscriptionID])
    }
}
