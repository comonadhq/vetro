import CapturePipeline
import CoreProtocol
import CryptoNoise
import Foundation
import InputEngine
import NetworkAdapters
import SwiftUI
import Testing
import TransportCore
@testable import VetroHost

@Suite("Host Tailnet Policy Picker Fail-Closed")
@MainActor
struct HostTailscalePolicyFailClosedTests {
    @Test(
        "Switching from Any Tailnet Peer to Allowed Logins revokes any-peer [control:aud11-picker-revokes-any-peer]"
    )
    func switchingFromAnyPeerToAllowedLoginsRevokesAnyPeerPolicyImmediately() async throws {
        let hostKey = NoisePrivateKey()
        let guestKey = NoisePrivateKey()
        let controller = try makeFailClosedPolicyController(hostKey: hostKey, guestKey: guestKey)

        try await controller.startHosting(port: 0)
        let guestClient = ClientQuicTransport(clientStaticKey: guestKey)
        let retryGuestClient = ClientQuicTransport(clientStaticKey: guestKey)
        do {
            let relayPort = try #require(await controller.tailnetRelayServer?.boundPort)
            await controller.selectTailscalePolicyMode(.anyPeer)
            #expect(controller.tailscalePeerPolicy == .anyOnlineTailnetPeer)

            _ = try await guestClient.connect(host: "127.0.0.1", port: relayPort, hostPublicKey: hostKey.publicKey)
            try await waitUntilMain { controller.isSharingBadgeVisible }
            #expect(controller.activeTransportKind == .tailscaleDirect)

            await controller.selectTailscalePolicyMode(.allowedLogins)
            #expect(controller.allowsOtherTailnetPeers == true)
            #expect(controller.tailscalePolicyMode == .allowedLogins)
            #expect(controller.tailscalePeerPolicy == nil)
            try await waitUntilMain { !controller.isSharingBadgeVisible }

            let deniedError = NetworkAdapterError.tailscalePeerDenied("remote Tailscale peer denied by host policy")
            await #expect(throws: deniedError) {
                _ = try await retryGuestClient.connect(
                    host: "127.0.0.1",
                    port: relayPort,
                    hostPublicKey: hostKey.publicKey
                )
            }
            try assertRemoteAccessStatusLine(
                on: controller,
                contains: "Active: Your account only. Enter logins and click Apply to allow others."
            )

            await controller.selectTailscalePolicyMode(.anyPeer)
            await controller.selectTailscalePolicyMode(.allowedTags)
            #expect(controller.allowsOtherTailnetPeers == true)
            #expect(controller.tailscalePolicyMode == .allowedTags)
            #expect(controller.tailscalePeerPolicy == nil)

            await controller.applyTailscalePeerPolicyDraft(mode: .allowedLogins, filterText: "guest@example.com")
            #expect(controller.tailscalePeerPolicy == .allowedLogins(["guest@example.com"]))
            _ = try await retryGuestClient.connect(
                host: "127.0.0.1",
                port: relayPort,
                hostPublicKey: hostKey.publicKey
            )
            try await waitUntilMain { controller.isSharingBadgeVisible }
            await controller.selectTailscalePolicyMode(.allowedTags)
            #expect(controller.tailscalePeerPolicy == nil)
            #expect(controller.tailscalePolicyFilterText.isEmpty)
            try await waitUntilMain { !controller.isSharingBadgeVisible }

            await retryGuestClient.close()
            await guestClient.close()
            await controller.stopHosting()
        } catch {
            await retryGuestClient.close()
            await guestClient.close()
            await controller.stopHosting()
            throw error
        }
    }

    @Test("reduceTailscalePolicyEditor enforces fail-closed invariants [control:aud11-policy-editor-laws]")
    func reduceTailscalePolicyEditorEnforcesFailClosedInvariants() {
        let initial = TailscalePolicyEditorState(
            allowsOtherPeers: false,
            mode: .allowedLogins,
            filterText: "",
            activePolicy: nil
        )
        let actions: [TailscalePolicyEditorAction] = [
            .setAllowsOtherPeers(true),
            .selectMode(.anyPeer),
            .selectMode(.allowedLogins),
            .applyDraft(mode: .allowedLogins, filterText: " , "),
            .applyDraft(mode: .allowedLogins, filterText: "alex@example.com, sam@example.com"),
            .selectMode(.allowedLogins),
            .selectMode(.allowedTags),
            .applyDraft(mode: .allowedTags, filterText: "tag:personal"),
            .selectMode(.anyPeer),
            .selectMode(.allowedTags),
            .setAllowsOtherPeers(false),
            .syncFromPolicy(.allowedLogins(["owner@example.com"])),
            .syncFromPolicy(nil)
        ]

        var state = initial
        for action in actions {
            let transition = TailscalePolicyTransition(state: state, action: action)
            let next = reduceTailscalePolicyEditor(transition)
            #expect(next == reduceTailscalePolicyEditor(transition))
            assertTailscalePolicyEditorInvariants(next)
            state = next
        }

        let anyPeer = reduceTailscalePolicyEditor(
            TailscalePolicyTransition(state: initial, action: .selectMode(.anyPeer))
        )
        #expect(anyPeer.activePolicy == .anyOnlineTailnetPeer)
        let switchedToLogins = reduceTailscalePolicyEditor(
            TailscalePolicyTransition(state: anyPeer, action: .selectMode(.allowedLogins))
        )
        #expect(switchedToLogins.allowsOtherPeers == true)
        #expect(switchedToLogins.mode == .allowedLogins)
        #expect(switchedToLogins.activePolicy == nil)
        #expect(tailscalePolicyStatusSummary(switchedToLogins).contains("Active: Your account only."))

        let applied = reduceTailscalePolicyEditor(
            TailscalePolicyTransition(
                state: switchedToLogins,
                action: .applyDraft(mode: .allowedLogins, filterText: "alex@example.com")
            )
        )
        #expect(tailscalePolicyStatusSummary(applied) == "Active: Allowed logins (alex@example.com).")
        var editedDraft = applied
        editedDraft.filterText = "alex@example.com, sam@example.com"
        #expect(
            tailscalePolicyStatusSummary(editedDraft)
                == "Active: Allowed logins (alex@example.com). Click Apply to save changes."
        )
    }
}

@MainActor
private func assertRemoteAccessStatusLine(on controller: HostSessionController, contains expected: String) throws {
    let paneText = try visibleText(
        of: RemoteAccessPane(controller: controller, isPairDevicePresented: .constant(false)),
        size: CGSize(width: 760, height: 960)
    )
    #expect(paneText.contains(expected))
}

private func assertTailscalePolicyEditorInvariants(_ state: TailscalePolicyEditorState) {
    if !state.allowsOtherPeers {
        #expect(state.activePolicy == nil)
    }
    switch state.activePolicy {
    case .none:
        break
    case .anyOnlineTailnetPeer:
        #expect(state.allowsOtherPeers == true)
        #expect(state.mode == .anyPeer)
    case .allowedLogins:
        #expect(state.allowsOtherPeers == true)
        #expect(state.mode == .allowedLogins)
    case .allowedTags:
        #expect(state.allowsOtherPeers == true)
        #expect(state.mode == .allowedTags)
    }
}

@MainActor
private func makeFailClosedPolicyController(
    hostKey: NoisePrivateKey,
    guestKey: NoisePrivateKey
) throws -> HostSessionController {
    let peerStore = InMemoryPeerStore(initialPeers: [
        PairedPeer(
            id: String(guestKey.publicKey.hexString.prefix(16)),
            name: "Guest iPhone",
            publicKey: guestKey.publicKey,
            pairedAtUnixSeconds: 100
        )
    ])
    let driver = try HostFakeTailnetDriver(
        status: .success(makeRunningTailnetStatus(selfNode: makeTailnetSelf(loginName: "owner@example.com"))),
        relaySources: everyHostLoopbackPort(from: "100.80.12.10"),
        whoisByAddress: [
            "100.80.12.10": .success(
                TailscalePeerIdentity(nodeID: "GUESTNODE1", loginName: "guest@example.com", isOnline: true)
            )
        ]
    )
    let display = DisplayDescriptor(id: 1, name: "Built-in", width: 640, height: 360, scaleFactor: 2)
    return try HostSessionController(
        hostStaticKey: hostKey,
        hostName: "Studio Mac",
        enableBonjour: false,
        peerStore: peerStore,
        captureSource: StubDisplayCaptureSource(displays: [display]),
        inputInjector: StubHIDInjector(),
        accessibilityChecker: StubAccessibilityChecker(trusted: true),
        screenRecordingChecker: StubScreenRecordingChecker(granted: true),
        lanAddressResolver: { "127.0.0.1" },
        hostTailnet: makeFakeHostTailnet(driver: driver),
        tailnetSettings: makeIsolatedHostTailnetSettings(hasStoredSignIn: true)
    )
}
