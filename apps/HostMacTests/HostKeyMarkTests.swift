import CryptoNoise
import Foundation
import NetworkAdapters
import Security
import SwiftUI
import Testing
@testable import VetroHost

@Suite("The mark of the first key of the Host", .serialized)
struct HostKeyMarkTests {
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
        let controller = try keychain.makeController(wish: .on, mark: mark)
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
        try await KeychainPeerStore(backend: keychain.makeBackend()).savePeer(makePairedPhone())

        await controller.startAgainWithANewKey()

        #expect(controller.hostPublicKey != nil)
        #expect(controller.pairedPeers.isEmpty)
        #expect(controller.shownDevices == .loaded(count: 0))
        #expect(try await KeychainPeerStore(backend: keychain.makeBackend()).loadPeers().isEmpty)
        #expect(keychain.partitions(holding: .identity) == [.login])
    }

    @Test(
        "A key that comes back ends the problem and keeps each device [control:host-key-comes-back]",
        arguments: [true, false]
    )
    @MainActor
    func keyComesBack(isPersonFaster: Bool) async throws {
        let keychain = SimulatedDualKeychain(hasEntitlement: false)
        let mark = HostKeyMark.inMemory()
        let key = try HostIdentityStore(backend: keychain.makeBackend(), mark: mark).loadOrCreateStaticKey()
        try await KeychainPeerStore(backend: keychain.makeBackend()).savePeer(makePairedPhone())
        let show = keychain.hideLogin()
        let controller = try keychain.makeController(wish: .on, mark: mark)
        controller.sharingRetryDelay = isPersonFaster ? .seconds(600) : .milliseconds(20)
        await controller.startManagingSharing(networkPaths: NoNetworkUpdates())
        #expect(controller.shownDevices == .keyMissing)
        #expect(!controller.isHosting)

        show()
        if isPersonFaster {
            await controller.startAgainWithANewKey()
        }
        try await waitUntilMain { controller.isHosting }

        #expect(controller.hostPublicKey == key.publicKey)
        #expect(controller.shownDevices == .loaded(count: 1))
        #expect(controller.lastError == nil)
        await controller.stopHosting()
    }
}
