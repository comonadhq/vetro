import CryptoNoise
import Foundation
import NetworkAdapters
import Security
import SwiftUI
import Testing
@testable import VetroHost

@Suite("The Host keeps its records in the login Keychain")
struct HostKeychainPartitionTests {
    private static let loginData = Data("login".utf8)
    private static let otherData = Data("other".utf8)

    @Test(
        "Each record stays in the login Keychain [control:host-keychain-entitlement-independent]",
        arguments: HostKeychainRecord.all, [true, false]
    )
    func recordComesFromTheLoginKeychain(record: HostKeychainRecord, hasEntitlement: Bool) throws {
        let keychain = SimulatedDualKeychain(hasEntitlement: hasEntitlement)
        let backend = keychain.makeBackend()
        keychain.put(Self.loginData, for: record, in: .login)
        if hasEntitlement {
            keychain.put(Self.otherData, for: record, in: .dataProtection)
        }

        #expect(try backend.readData(service: record.service, account: record.account) == Self.loginData)
        #expect(try backend.readSecretData(service: record.service, account: record.account) == Self.loginData)
        #expect(try backend.hasData(service: record.service, account: record.account))
        let newData = Data("new".utf8)
        try backend.writeData(newData, service: record.service, account: record.account)

        #expect(keychain.data(for: record, in: .login) == newData)
        #expect(keychain.data(for: record, in: .dataProtection) == (hasEntitlement ? Self.otherData : nil))
        try backend.deleteData(service: record.service, account: record.account)
        #expect(keychain.partitions(holding: record).isEmpty)
        #expect(keychain.queriesWithNoChoice == 0)
    }

    @Test(
        "A record that is only in the other Keychain gives an error [control:host-keychain-other-only]",
        arguments: HostKeychainRecord.all
    )
    func recordOnlyInTheOtherKeychainGivesAnError(record: HostKeychainRecord) {
        let keychain = SimulatedDualKeychain()
        let backend = keychain.makeBackend()
        keychain.put(Self.otherData, for: record, in: .dataProtection)
        let error = SystemKeychainRecordBackend.savedByANewerVersion

        #expect(throws: error) { try backend.readData(service: record.service, account: record.account) }
        #expect(throws: error) { try backend.readSecretData(service: record.service, account: record.account) }
        #expect(throws: error) { try backend.hasData(service: record.service, account: record.account) }
    }

    @Test(
        "A record that a newer version moved is never a missing record [control:host-keychain-moved-marker]",
        arguments: HostKeychainRecord.all, [true, false]
    )
    func movedRecordIsNotMissing(record: HostKeychainRecord, hasEntitlement: Bool) throws {
        let keychain = SimulatedDualKeychain(hasEntitlement: hasEntitlement)
        let backend = keychain.makeBackend()
        keychain.putMarker(for: record)
        keychain.put(Self.otherData, for: record, in: .dataProtection)
        let error = SystemKeychainRecordBackend.savedByANewerVersion

        #expect(throws: error) { try backend.readData(service: record.service, account: record.account) }
        #expect(throws: error) { try backend.readSecretData(service: record.service, account: record.account) }
        #expect(try backend.hasData(service: record.service, account: record.account))
        #expect(throws: NetworkAdapterError.self) {
            try HostIdentityStore(backend: backend, service: record.service, account: record.account)
                .loadOrCreateStaticKey()
        }
        #expect(throws: error) {
            try backend.writeData(Self.loginData, service: record.service, account: record.account)
        }
        #expect(keychain.data(for: record, in: .login) == SimulatedDualKeychain.markerByte)

        let secretReads = keychain.secretReads
        guard hasEntitlement else {
            #expect(throws: error) { try backend.deleteData(service: record.service, account: record.account) }
            #expect(keychain.partitions(holding: record) == [.login, .dataProtection])
            #expect(keychain.secretReads == secretReads)
            return
        }
        try backend.deleteData(service: record.service, account: record.account)
        #expect(keychain.partitions(holding: record).isEmpty)
    }

    @Test("An earlier release refuses the marker as each kind of record [control:host-keychain-marker-unreadable]")
    func markerIsNoRecord() async throws {
        let backend = StubIdentityKeychainBackend()
        for record in HostKeychainRecord.all {
            try backend.writeData(
                SimulatedDualKeychain.markerByte,
                service: record.service,
                account: record.account
            )
        }

        #expect(throws: NetworkAdapterError.self) { try HostIdentityStore(backend: backend).loadOrCreateStaticKey() }
        #expect(throws: NetworkAdapterError.self) { try HostTailnetStateKeyStore(backend: backend).loadOrCreateKey() }
        #expect(throws: NetworkAdapterError.self) { try HostCloudflareConfigStore(backend: backend).loadConfig() }
        #expect(throws: HostUnlockPasswordStoreError.self) {
            try HostUnlockPasswordStore(backend: backend).loadPassword()
        }
        await #expect(throws: NetworkAdapterError.self) { try await KeychainPeerStore(backend: backend).loadPeers() }
        await #expect(throws: NetworkAdapterError.self) { try await HostRevokeMarks(backend: backend).loadMarks() }
    }

    @Test(
        "The Host makes no new key when it cannot rule out an old one [control:host-keychain-no-second-key]",
        arguments: [errSecSuccess, errSecInteractionNotAllowed]
    )
    func noSecondKey(lookupStatus: OSStatus) {
        let keychain = SimulatedDualKeychain()
        keychain.setLookupStatus(lookupStatus, in: .dataProtection)

        #expect(throws: NetworkAdapterError.self) {
            try HostIdentityStore(backend: keychain.makeBackend()).loadOrCreateStaticKey()
        }
        #expect(throws: NetworkAdapterError.self) {
            try HostTailnetStateKeyStore(backend: keychain.makeBackend()).loadOrCreateKey()
        }

        #expect(keychain.partitions(holding: .identity).isEmpty)
        #expect(keychain.partitions(holding: .tailnetKey).isEmpty)
    }

    @Test(
        "A first start makes one key in the login Keychain and keeps it [control:host-keychain-first-start]",
        arguments: [SecurityKeychainOperations.statusItemNotFound, errSecMissingEntitlement]
    )
    func firstStartMakesOneKey(lookupStatus: OSStatus) throws {
        let keychain = SimulatedDualKeychain(
            hasEntitlement: lookupStatus == SecurityKeychainOperations
                .statusItemNotFound
        )
        keychain.setLookupStatus(lookupStatus, in: .dataProtection)
        let store = HostIdentityStore(backend: keychain.makeBackend())

        let key = try store.loadOrCreateStaticKey()

        #expect(try store.loadOrCreateStaticKey().rawRepresentation == key.rawRepresentation)
        #expect(keychain.partitions(holding: .identity) == [.login])
    }

    @Test(
        "Records of a newer Vetro do not look like a Mac with no device [control:host-newer-keychain-words]",
        arguments: [[HostKeychainRecord.identity, .peers], [.identity]]
    )
    @MainActor
    func recordsOfANewerVersionNameTheUpdate(moved: [HostKeychainRecord]) async throws {
        let keychain = SimulatedDualKeychain(hasEntitlement: false)
        for record in moved {
            keychain.putMarker(for: record)
        }
        let controller = try makeController(keychain: keychain, wish: .on)
        let message = HostErrorNotice.savedByANewerVersion.message
        #expect(controller.errorMessage(in: .hosting) == message)

        await controller.startManagingSharing(networkPaths: NoNetworkUpdates())
        controller.stopManagingSharing()

        #expect(controller.errorMessage(in: .hosting) == message)
        #expect(!controller.isHosting)
        #expect(controller.emptyDevicesLine == message)
        #expect(controller.connectStatus(needsLoginItemApproval: false).line.contains("Update Vetro for Mac."))
        let devices = try visibleText(
            of: DevicesPane(controller: controller) {},
            size: CGSize(width: 700, height: 420),
            expecting: [message]
        )
        let sheet = try visibleText(of: PairDeviceSheet(controller: controller), expecting: [message])
        #expect(controller.remoteSetupNextStep == message)
        for text in [devices, sheet] {
            #expect(text.localizedCaseInsensitiveContains(message))
            #expect(!text.localizedCaseInsensitiveContains("Scan this code"))
            #expect(!text.localizedCaseInsensitiveContains("No paired devices yet"))
            #expect(!text.localizedCaseInsensitiveContains("Start sharing to show"))
        }
        #expect(keychain.data(for: .identity, in: .login) == SimulatedDualKeychain.markerByte)
    }

    @Test("After a reset of the Keychain, the Host makes no second key [control:host-key-mark-no-second-key]")
    func resetKeychainGivesNoSecondKey() throws {
        let keychain = SimulatedDualKeychain(hasEntitlement: false)
        let mark = HostKeyMark.inMemory()
        let earlierRelease = HostIdentityStore(backend: keychain.makeBackend())
        let store = earlierRelease.remembering(with: mark)
        let key = try earlierRelease.loadOrCreateStaticKey()
        #expect(!mark.isSet)
        #expect(try store.loadOrCreateStaticKey().rawRepresentation == key.rawRepresentation)
        #expect(mark.isSet)

        keychain.resetLogin()
        #expect(throws: HostIdentityStore.keyIsMissing) { try store.loadOrCreateStaticKey() }
        #expect(keychain.partitions(holding: .identity).isEmpty)

        store.forgetMissingKey()
        #expect(try store.loadOrCreateStaticKey().rawRepresentation != key.rawRepresentation)
        #expect(mark.isSet)
    }

    @Test("A missing key has its own words, and only a person starts again [control:host-key-missing-words]")
    @MainActor
    func missingKeyHasItsOwnWords() async throws {
        let keychain = SimulatedDualKeychain(hasEntitlement: false)
        let mark = HostKeyMark.inMemory()
        mark.set()
        let controller = try makeController(keychain: keychain, wish: .on, mark: mark)
        await controller.readPairedDevices()
        controller.lastError = HostErrorNotice(area: .tunnel, message: "Another problem.")
        let words = "does not have the key of Vetro now"

        let devices = try visibleText(
            of: DevicesPane(controller: controller) {},
            size: CGSize(width: 700, height: 420),
            expecting: [words]
        )
        let sheet = try visibleText(of: PairDeviceSheet(controller: controller), expecting: ["cannot pair"])
        #expect(devices.localizedCaseInsensitiveContains(words))
        for text in [devices, sheet] {
            #expect(!text.localizedCaseInsensitiveContains("No paired devices yet"))
            #expect(!text.localizedCaseInsensitiveContains("Start sharing to show"))
        }
        #expect(controller.connectStatus(needsLoginItemApproval: false).step == .startAgain)
        #expect(controller.hostPublicKey == nil)

        await controller.startAgainWithANewKey()

        #expect(controller.hostPublicKey != nil)
        #expect(controller.shownDevices == .loaded(count: 0))
        #expect(keychain.partitions(holding: .identity) == [.login])
    }

    @Test("Moved revoke marks and node IDs name the update [control:host-moved-marks-words]")
    @MainActor
    func movedMarksNameTheUpdate() async throws {
        let keychain = SimulatedDualKeychain(hasEntitlement: false)
        keychain.putMarker(for: .revokeMarks)
        let controller = try makeController(keychain: keychain, wish: .on)
        let error = SystemKeychainRecordBackend.savedByANewerVersion

        await #expect(throws: error) { try await controller.startHosting(port: 0) }

        #expect(controller.lastError == .savedByANewerVersion)
        #expect(tailnetSignOutFailureLine(.nodeIDsRemain(error)) == HostErrorNotice.savedByANewerVersion.message)
    }

    @Test("Before the first read, no page says that no device is paired [control:host-unread-devices-words]")
    @MainActor
    func unreadDevicesAreNotMissingDevices() throws {
        let controller = try makeController(keychain: SimulatedDualKeychain(), wish: .on)
        controller.isHosting = true
        let words = "Vetro reads its devices"

        let devices = try visibleText(
            of: DevicesPane(controller: controller) {},
            size: CGSize(width: 700, height: 420),
            expecting: [words]
        )
        let sheet = try visibleText(of: PairDeviceSheet(controller: controller), expecting: [words])

        #expect(controller.sharing.devices == .unread)
        for text in [devices, sheet] {
            #expect(text.localizedCaseInsensitiveContains(words))
            #expect(!text.localizedCaseInsensitiveContains("No paired devices yet"))
            #expect(!text.localizedCaseInsensitiveContains("Scan this code"))
        }
    }

    @Test("A failed read of the devices keeps the known devices [control:host-unreadable-devices-stay]")
    @MainActor
    func failedReadKeepsTheKnownDevices() async throws {
        let keychain = StubIdentityKeychainBackend()
        let store = KeychainPeerStore(backend: keychain)
        try await store.savePeer(PairedPeer(
            id: "phone",
            name: "Alex iPhone",
            publicKey: NoisePrivateKey().publicKey,
            pairedAtUnixSeconds: 1000
        ))
        let controller = try HostSessionController(
            hostStaticKey: NoisePrivateKey(),
            enableBonjour: false,
            peerStore: store,
            revokeMarkStore: InMemoryRevokeMarkStore(),
            accessibilityChecker: StubAccessibilityChecker(trusted: true),
            screenRecordingChecker: StubScreenRecordingChecker(granted: true),
            tailnetSettings: makeIsolatedHostTailnetSettings()
        )
        await controller.readPairedDevices()
        keychain.setFailError(.peerPersistenceFailed("the Keychain is locked"))

        try await controller.startHosting(port: 0)
        _ = try await controller.beginPairing(mode: .qrCode)
        try #require(controller.activePairingOffer != nil)
        await controller.requestTailnetSignOut()
        let sheet = try visibleText(
            of: PairDeviceSheet(controller: controller),
            expecting: [HostKeychainProblem.devices.message]
        )
        await controller.stopHosting()

        #expect(controller.pairedPeers.map(\.name) == ["Alex iPhone"])
        #expect(controller.sharing.devices == .unreadable)
        #expect(sheet.localizedCaseInsensitiveContains(HostKeychainProblem.devices.message))
        #expect(!sheet.localizedCaseInsensitiveContains("Scan this code"))
        #expect(!sheet.localizedCaseInsensitiveContains("Show Manual Details"))
        #expect(controller.remoteSetup.signOutConfirmation?.message
            == "Vetro cannot read its devices. Each device can lose remote access to this Mac.")
    }

    @MainActor
    private func makeController(
        keychain: SimulatedDualKeychain,
        wish: SharingWish,
        mark: HostKeyMark = .inMemory()
    ) throws -> HostSessionController {
        let backend = keychain.makeBackend()
        return try HostSessionController(
            identityStore: HostIdentityStore(backend: backend, mark: mark),
            enableBonjour: false,
            peerStore: KeychainPeerStore(backend: backend),
            revokeMarkStore: HostRevokeMarks(backend: backend),
            accessibilityChecker: StubAccessibilityChecker(trusted: true),
            screenRecordingChecker: StubScreenRecordingChecker(granted: true),
            tailnetSettings: makeIsolatedHostTailnetSettings(),
            sharingSettings: .inMemory(wish: wish)
        )
    }
}
