import Foundation

struct DeviceGroup: Codable, Equatable, Hashable, Identifiable, Sendable {
    static let suggestedPresetNames: [LocalizedStringResource] = ["Home", "Work", "Servers"]

    let id: String
    let name: String
    let createdAtUnixSeconds: Int64
}

actor DeviceGroupStore {
    static let defaultService = "uk.co.comonad.vetro.client.groups"
    static let defaultAccount = "device-groups-v1"

    private let backend: any ClientKeychainBackend
    private let service: String
    private let account: String

    init(
        backend: any ClientKeychainBackend = SystemClientKeychainBackend(),
        service: String = DeviceGroupStore.defaultService,
        account: String = DeviceGroupStore.defaultAccount
    ) {
        self.backend = backend
        self.service = service
        self.account = account
    }

    func loadGroups() throws(ClientKeychainError) -> [DeviceGroup] {
        guard let rawData = try backend.readData(service: service, account: account) else {
            return []
        }
        let decoded: [DeviceGroup]
        do {
            decoded = try JSONDecoder().decode([DeviceGroup].self, from: rawData)
        } catch {
            throw .decodingFailed("Failed to decode device groups")
        }
        var seenIDs: Set<String> = []
        var seenUUIDs: Set<UUID> = []
        for group in decoded {
            guard seenIDs.insert(group.id).inserted else {
                throw .decodingFailed("Duplicate device group identifier")
            }
            if let uuid = UUID(uuidString: group.id) {
                guard seenUUIDs.insert(uuid).inserted else {
                    throw .decodingFailed("Duplicate device group identifier")
                }
            }
        }
        return decoded.sorted {
            $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending
        }
    }

    func createGroup(name rawName: String, nowUnixSeconds: Int64) throws(ClientKeychainError) -> DeviceGroup {
        let trimmed = rawName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            throw .writeFailed("Device Group name cannot be empty.")
        }
        var groups = try loadGroups()
        if let existing = groups.first(where: { $0.name.caseInsensitiveCompare(trimmed) == .orderedSame }) {
            return existing
        }
        let created = DeviceGroup(
            id: UUID().uuidString,
            name: trimmed,
            createdAtUnixSeconds: nowUnixSeconds
        )
        groups.append(created)
        groups.sort { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
        try persist(groups)
        return created
    }

    func deleteGroup(id: String) throws(ClientKeychainError) {
        var groups = try loadGroups()
        let before = groups.count
        groups.removeAll { $0.id == id }
        guard groups.count != before else {
            return
        }
        if groups.isEmpty {
            try backend.deleteData(service: service, account: account)
        } else {
            try persist(groups)
        }
    }

    private func persist(_ groups: [DeviceGroup]) throws(ClientKeychainError) {
        let encoded: Data
        do {
            encoded = try JSONEncoder().encode(groups)
        } catch {
            throw .writeFailed("Failed to encode device groups")
        }
        try backend.writeData(encoded, service: service, account: account)
    }
}
