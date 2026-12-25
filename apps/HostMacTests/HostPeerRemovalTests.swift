import CryptoNoise
import Foundation
import Testing
@testable import NetworkAdapters
@testable import VetroHost

@Suite("The Mac removes a phone")
@MainActor
struct HostPeerRemovalTests {
    @Test("A removed phone cannot lock the Mac while the phone of the Session stalls [control:removed-phone-no-lock]")
    func removedPhoneDoesNotLock() async throws {
        let harness = try HostPowerAuthorityHarness()
        let controller = harness.controller
        try await controller.startHosting(port: 0)
        let listeningPort = controller.listeningPort
        let client = try await harness.openSession()
        let stalledWrite = try await harness.stallControlWrites()
        defer { stalledWrite.release() }
        let removed = try #require(await harness.peers.loadPeers().first { $0.id == "phone-1" })

        let removal = Task { try await controller.revokePeer(removed) }
        #expect(await stalledWrite.waitUntilEntered())
        await #expect(throws: NetworkAdapterError.unauthorizedPeer) {
            _ = try await harness.sendQuick(.lock, from: harness.quickPhoneKey, to: listeningPort)
        }

        #expect(harness.port.lockCalls == 0)
        stalledWrite.release()
        try await removal.value
        await client.close()
        await controller.stopHosting()
    }

    @Test("A phone that stops to read cannot delay its own removal [control:stalled-phone-removed]")
    func stalledPhoneIsRemoved() async throws {
        let harness = try HostPowerAuthorityHarness()
        let controller = harness.controller
        try await controller.startHosting(port: 0)
        let client = try await harness.openSession()
        let stalledWrite = try await harness.stallControlWrites()
        defer { stalledWrite.release() }
        let removed = try #require(await harness.peers.loadPeers().first { $0.id == "phone-0" })

        let removal = Task { try await controller.revokePeer(removed) }
        try await waitUntilMain { controller.activeSessionID == nil }
        try await waitUntilMain {
            let peers = await (try? harness.peers.loadPeers()) ?? []
            return !peers.contains { $0.id == "phone-0" }
        }

        stalledWrite.release()
        try await removal.value
        await client.close()
        await controller.stopHosting()
    }

    @Test("A phone whose removal fails stays in the list of devices [control:failed-removal-listed]")
    func failedRemovalKeepsTheList() async throws {
        let harness = try HostPowerAuthorityHarness()
        let controller = harness.controller
        try await controller.startHosting(port: 0)
        let listed = controller.pairedPeers.map(\.id)
        let removed = try #require(controller.pairedPeers.first)
        await harness.peers.failFromNowOn()

        await #expect(throws: NetworkAdapterError.peerPersistenceFailed("remove a peer")) {
            try await controller.revokePeer(removed)
        }

        #expect(listed.count == 3)
        #expect(controller.pairedPeers.map(\.id) == listed)
        await controller.stopHosting()
    }

    @Test("A removal that fails says so in Devices [control:host-removal-error]")
    func failedRemovalShowsItsError() async throws {
        let harness = try HostPowerAuthorityHarness()
        let controller = harness.controller
        try await controller.startHosting(port: 0)
        let removed = try #require(controller.pairedPeers.first)
        await harness.peers.failFromNowOn()
        try? await controller.revokePeer(removed)

        let message = "This Mac could not remove the device. Restart this Mac and sign in, then try again."
        #expect(controller.errorMessage(in: .devices) == message)
        let text = try visibleText(
            of: DevicesPane(controller: controller, pairDevice: {}),
            size: CGSize(width: 700, height: 700),
            expecting: [message]
        )
        #expect(text.localizedCaseInsensitiveContains(message))
        await controller.stopHosting()
    }
}
