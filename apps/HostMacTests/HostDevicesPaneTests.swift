import AppKit
import CryptoKit
import Foundation
import SwiftUI
import Testing
import TransportCore
@testable import NetworkAdapters
@testable import VetroHost

@Suite("Host Devices pane")
@MainActor
struct HostDevicesPaneTests {
    @Test("While the Devices pane shows, a paired Client row follows the node status from Idle to Direct")
    func devicesPaneRowFollowsTheNodeStatus() async throws {
        let clientID = try TailnetStableNodeID(validating: "CLIENTA1")
        let peerStore = InMemoryPeerStore(initialPeers: [makePairedPeer(name: "Field Tablet", tailnetNodeID: clientID)])
        let driver = try HostFakeTailnetDriver(status: .success(makeRunningTailnetStatus(
            selfNode: makeTailnetSelf(),
            peers: [makePeerStatus(clientID, currentAddress: nil)]
        )))
        let tailnet = HostTailnet(
            driver: driver,
            configuration: TailnetNodeConfiguration(
                nodeName: .vetroNode(deviceName: "Studio Mac"),
                stateDirectory: FileManager.default.temporaryDirectory
                    .appending(path: "vetro-host-devices-\(UUID().uuidString)"),
                stateKey: SymmetricKey(size: .bits256)
            ),
            polling: TailnetStatusPolling(interval: .milliseconds(10), maxBackoff: .milliseconds(80))
        )
        let controller = try makeRemoteSetupHost(
            hostTailnet: tailnet,
            tailnetSettings: makeIsolatedHostTailnetSettings(hasStoredSignIn: true),
            peerStore: peerStore,
            remoteSetupClock: HostManualClock()
        )
        try await controller.startHosting(port: 0)
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 640, height: 480),
            styleMask: [.titled],
            backing: .buffered,
            defer: false
        )
        window.isReleasedWhenClosed = false
        window.contentView = NSHostingView(rootView: DevicesPane(controller: controller) {})
        window.orderFront(nil)

        try await waitUntilMain { controller.remoteSetupPairedClients.first?.pathWord == "Idle" }
        try await driver.setStatus(.success(makeRunningTailnetStatus(
            selfNode: makeTailnetSelf(),
            peers: [makePeerStatus(clientID, currentAddress: "203.0.113.5:41641")]
        )))
        try await waitUntilMain { controller.remoteSetupPairedClients.first?.pathWord == "Direct" }

        #expect(controller.remoteSetupPairedClients.map(\.pathWord) == ["Direct"])
        window.orderOut(nil)
        window.contentView = nil
        await controller.stopHosting()
    }
}
