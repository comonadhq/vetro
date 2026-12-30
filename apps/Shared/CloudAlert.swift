import CloudKit
import CoreProtocol
import Foundation
import NetworkAdapters
import Observation

enum CloudAlert {
    static let containerID = "iCloud.uk.co.comonad.vetro"
    static let recordType = "VetroApprovalAlert"
    static let addressKey = "routingAddress"
    static let payloadKey = "sealedAlert"
    static let notificationText = "A Mac needs your answer."
    static let notificationCategoryID = "vetro.mac.prompt"
    static let allowActionID = "vetro.alert.allow"
    static let denyActionID = "vetro.alert.deny"
    static let showMacActionID = "vetro.alert.showMac"
    static let sealedByteCount = ApprovalAlert.byteCount + 28

    static func record(_ alert: SealedAlert) -> CKRecord? {
        guard alert.address.count == ApprovalAlertSeal.addressByteCount,
              alert.sealed.count == sealedByteCount else { return nil }
        let id = CKRecord.ID(recordName: alert.recordID.uuidString)
        let record = CKRecord(recordType: recordType, recordID: id)
        record[addressKey] = alert.address.base64EncodedString()
        record[payloadKey] = alert.sealed.base64EncodedString()
        return record
    }

    static func payload(_ value: String) -> Data? {
        guard value.utf8.count <= 100, let data = Data(base64Encoded: value),
              data.count == sealedByteCount else { return nil }
        return data
    }
}

@MainActor
@Observable
final class CloudAlertAccount {
    let container = CKContainer(identifier: CloudAlert.containerID)
    private(set) var route: AlertRoute = .noAccount
    private var checkID = UUID()
    private var changes: Task<Void, Never>?

    var database: CKDatabase { container.privateCloudDatabase }

    func observe(onChange: @escaping @MainActor () -> Void) {
        changes?.cancel()
        changes = Task { [weak self] in
            let changes = NotificationCenter.default.notifications(named: .CKAccountChanged)
            await self?.check()
            onChange()
            for await _ in changes {
                guard let self, !Task.isCancelled else { return }
                await check()
                onChange()
            }
        }
    }

    func check() async {
        let id = UUID()
        checkID = id
        let status = try? await container.accountStatus()
        guard id == checkID else { return }
        route = status == .available ? .ready : .noAccount
    }
}
