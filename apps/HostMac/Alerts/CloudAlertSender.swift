import CloudKit
import Foundation
import NetworkAdapters
import Security

@MainActor
final class CloudAlertSender: ApprovalAlertSending {
    private static let cleanupKey = "uk.co.comonad.vetro.pendingAlertRemovals"
    private let account = CloudAlertAccount()
    private let defaults: UserDefaults
    private var inFlight = Set<UUID>()

    var route: AlertRoute { account.route }

    static func live(defaults: UserDefaults) -> any ApprovalAlertSending {
        guard let task = SecTaskCreateFromSelf(nil),
              let containers = SecTaskCopyValueForEntitlement(
                  task, "com.apple.developer.icloud-container-identifiers" as CFString, nil
              ) as? [String], containers.contains(CloudAlert.containerID) else {
            return NoAlertSender()
        }
        return CloudAlertSender(defaults: defaults)
    }

    private init(defaults: UserDefaults) {
        self.defaults = defaults
        account.observe { [weak self] in
            self?.removeOldRecords()
        }
    }

    private var pending: Set<UUID> {
        get { Set((defaults.stringArray(forKey: Self.cleanupKey) ?? []).compactMap(UUID.init(uuidString:))) }
        set { defaults.set(newValue.map(\.uuidString), forKey: Self.cleanupKey) }
    }

    private func removeOldRecords() {
        guard route == .ready else { return }
        let old = pending.subtracting(inFlight)
        Task {
            for id in old { await remove(recordID: id) }
        }
    }

    func send(_ alert: SealedAlert) async -> Bool {
        guard route == .ready, let record = CloudAlert.record(alert) else { return false }
        pending.insert(alert.recordID)
        inFlight.insert(alert.recordID)
        let operation = CKModifyRecordsOperation(recordsToSave: [record])
        operation.configuration.timeoutIntervalForRequest = 4
        operation.configuration.timeoutIntervalForResource = 6
        operation.qualityOfService = .userInitiated
        return await withCheckedContinuation { continuation in
            operation.modifyRecordsResultBlock = { result in
                switch result {
                case .success: continuation.resume(returning: true)
                case .failure: continuation.resume(returning: false)
                }
            }
            account.database.add(operation)
        }
    }

    func remove(recordID: UUID) async {
        inFlight.remove(recordID)
        guard pending.contains(recordID) else { return }
        do {
            _ = try await account.database.deleteRecord(withID: CKRecord.ID(recordName: recordID.uuidString))
        } catch let error as CKError where error.code == .unknownItem {
            pending.remove(recordID)
            return
        } catch {
            return
        }
        pending.remove(recordID)
    }
}
