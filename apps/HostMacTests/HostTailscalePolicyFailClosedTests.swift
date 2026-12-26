import CapturePipeline
import CoreProtocol
import CryptoNoise
import Foundation
import InputEngine
import NetworkAdapters
import SwiftUI
import Synchronization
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
        let (controller, _) = try makeFailClosedPolicyController(hostKey: hostKey, guestKey: guestKey)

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
            try await waitUntilMain { controller.isSharingBadgeVisible == false }

            let deniedError = NetworkAdapterError.tailscalePeerDenied("remote Tailscale peer denied by host policy")
            await #expect(throws: deniedError) {
                _ = try await retryGuestClient.connect(
                    host: "127.0.0.1",
                    port: relayPort,
                    hostPublicKey: hostKey.publicKey
                )
            }
            #expect(controller.tailscalePolicyStatusLine.contains(
                "Active: Your account only. Enter logins and click Apply to allow others."
            ))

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
            try await waitUntilMain { controller.isSharingBadgeVisible == false }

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

    @Test("Revoking Any Tailnet Peer evicts guest immediately while earlier whois verification is held open")
    func revokingAnyPeerDoesNotBlockOnEarlierSlowWhoisVerification() async throws {
        let hostKey = NoisePrivateKey()
        let guestKey = NoisePrivateKey()
        let (controller, driver) = try makeFailClosedPolicyController(hostKey: hostKey, guestKey: guestKey)
        let whoisGate = HostBoundedPauseGate()
        try await controller.startHosting(port: 0)
        let guestClient = ClientQuicTransport(clientStaticKey: guestKey)
        let retryGuestClient = ClientQuicTransport(clientStaticKey: guestKey)
        var slowUpdateTask: Task<Void, Never>?
        var revokeTask: Task<Void, Never>?
        do {
            try await whoisGate.releasingOnExit {
                let relayPort = try await connectGuestUnderAnyPeer(
                    controller: controller,
                    guestClient: guestClient,
                    hostPublicKey: hostKey.publicKey
                )
                await driver.pauseNextWhois(for: "100.80.12.10", on: whoisGate)
                slowUpdateTask = Task { @MainActor in
                    await controller.selectTailscalePolicyMode(.anyPeer)
                }
                #expect(await whoisGate.waitUntilEntered(timeout: .seconds(2)))

                let revoke = await startBoundedMainAction(timeout: .seconds(2)) {
                    await controller.selectTailscalePolicyMode(.allowedLogins)
                }
                revokeTask = revoke.task
                #expect(revoke.completed)
                #expect(controller.tailscalePeerPolicy == nil)
                #expect(controller.isTailscalePolicySyncPending == false)
                #expect(await controller.tailnetRelayServer?.activeSessionID == nil)
                try await waitUntilMain { controller.isSharingBadgeVisible == false }
                #expect(controller.tailscalePolicyStatusLine.contains(
                    "Active: Your account only. Enter logins and click Apply to allow others."
                ))
                try await assertGuestDenied(
                    client: retryGuestClient,
                    relayPort: relayPort,
                    hostPublicKey: hostKey.publicKey
                )
            }
            await revokeTask?.value
            await slowUpdateTask?.value
            #expect(controller.tailscalePeerPolicy == nil)
            await retryGuestClient.close()
            await guestClient.close()
            await controller.stopHosting()
        } catch {
            whoisGate.release()
            await revokeTask?.value
            await slowUpdateTask?.value
            await retryGuestClient.close()
            await guestClient.close()
            await controller.stopHosting()
            throw error
        }
    }

    @Test("Pending install keeps showing confirmed policy and preserves queued revocation before a later Apply")
    func pendingInstallShowsConfirmedPolicyAndPreservesIntermediateRevocation() async throws {
        let hostKey = NoisePrivateKey()
        let guestKey = NoisePrivateKey()
        let (controller, _) = try makeFailClosedPolicyController(hostKey: hostKey, guestKey: guestKey)
        let installGate = HostBoundedPauseGate()
        try await controller.startHosting(port: 0)
        let guestClient = ClientQuicTransport(clientStaticKey: guestKey)
        var revokeTask: Task<Void, Never>?
        var applyTask: Task<Void, Never>?
        do {
            try await installGate.releasingOnExit {
                _ = try await connectGuestUnderAnyPeer(
                    controller: controller,
                    guestClient: guestClient,
                    hostPublicKey: hostKey.publicKey
                )
                controller.tailscalePolicyInstallTask = Task {
                    await installGate.pauseOnce()
                    return nil
                }
                revokeTask = Task { @MainActor in
                    await controller.selectTailscalePolicyMode(.allowedLogins)
                }
                try await waitUntilMain { controller.tailscalePolicyMode == .allowedLogins }
                #expect(controller.tailscalePeerPolicy == .anyOnlineTailnetPeer)
                #expect(controller.isTailscalePolicySyncPending)
                let pendingPaneText = try renderRemoteAccessText(on: controller, expecting: anyDeviceLine)
                #expect(pendingPaneText.contains(anyDeviceLine))
                #expect(pendingPaneText.lacks("Active: Your account only."))

                applyTask = Task { @MainActor in
                    await controller.applyTailscalePeerPolicyDraft(
                        mode: .allowedLogins,
                        filterText: "guest@example.com"
                    )
                }
                try await waitUntilMain { controller.tailscalePolicyFilterText == "guest@example.com" }
                #expect(controller.tailscalePeerPolicy == .anyOnlineTailnetPeer)
            }
            await revokeTask?.value
            await applyTask?.value
            #expect(controller.tailscalePeerPolicy == .allowedLogins(["guest@example.com"]))
            #expect(controller.isTailscalePolicySyncPending == false)
            #expect(await controller.tailnetRelayServer?.activeSessionID == nil)
            try await waitUntilMain { controller.isSharingBadgeVisible == false }
            #expect(controller.tailscalePolicyStatusLine == "Active: Allowed logins (guest@example.com).")
            await guestClient.close()
            await controller.stopHosting()
        } catch {
            installGate.release()
            await revokeTask?.value
            await applyTask?.value
            await guestClient.close()
            await controller.stopHosting()
            throw error
        }
    }

    @Test("Turning off other peers keeps pending status visible in the Access group until install finishes")
    func disablingOtherPeersKeepsPendingStatusVisibleUntilInstallCompletes() async throws {
        let hostKey = NoisePrivateKey()
        let guestKey = NoisePrivateKey()
        let (controller, _) = try makeFailClosedPolicyController(hostKey: hostKey, guestKey: guestKey)
        let installGate = HostBoundedPauseGate()
        try await controller.startHosting(port: 0)
        let guestClient = ClientQuicTransport(clientStaticKey: guestKey)
        var disableTask: Task<Void, Never>?
        do {
            try await installGate.releasingOnExit {
                _ = try await connectGuestUnderAnyPeer(
                    controller: controller,
                    guestClient: guestClient,
                    hostPublicKey: hostKey.publicKey
                )
                controller.tailscalePolicyInstallTask = Task {
                    await installGate.pauseOnce()
                    return nil
                }
                disableTask = Task { @MainActor in
                    await controller.setAllowsOtherTailnetPeers(false)
                }
                try await waitUntilMain { controller.allowsOtherTailnetPeers == false }
                #expect(controller.tailscalePeerPolicy == .anyOnlineTailnetPeer)
                #expect(controller.isTailscalePolicySyncPending)
                let pendingGroupText = try renderAccessGroupText(on: controller, expecting: anyDeviceLine)
                #expect(pendingGroupText.contains(anyDeviceLine))
                #expect(pendingGroupText.lacks("Active: Your account only."))
            }
            await disableTask?.value
            #expect(controller.allowsOtherTailnetPeers == false)
            #expect(controller.tailscalePeerPolicy == nil)
            #expect(controller.isTailscalePolicySyncPending == false)
            #expect(await controller.tailnetRelayServer?.activeSessionID == nil)
            try await waitUntilMain { controller.isSharingBadgeVisible == false }
            let settledGroupText = try renderAccessGroupText(on: controller)
            #expect(settledGroupText.lacks("Updating policy"))
            #expect(settledGroupText.lacks("Active:"))
            await guestClient.close()
            await controller.stopHosting()
        } catch {
            installGate.release()
            await disableTask?.value
            await guestClient.close()
            await controller.stopHosting()
            throw error
        }
    }
}

extension HostTailscalePolicyFailClosedTests {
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
            assertTailscalePolicyEditorInvariants(next)
            state = next
        }

        let unsortedDraft = "d@example.com, c@example.com, b@example.com, a@example.com"
        let sorted = reduceTailscalePolicyEditor(
            TailscalePolicyTransition(
                state: initial,
                action: .applyDraft(mode: .allowedLogins, filterText: unsortedDraft)
            )
        )
        #expect(sorted.filterText == "a@example.com, b@example.com, c@example.com, d@example.com")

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

    @Test("tailscalePolicyStatusSummary shows confirmed policy while sync is pending")
    func statusSummaryShowsConfirmedPolicyWhileSyncPending() {
        let pendingFromAnyPeer = TailscalePolicyEditorState(
            allowsOtherPeers: true,
            mode: .allowedLogins,
            filterText: "",
            activePolicy: .anyOnlineTailnetPeer
        )
        #expect(
            tailscalePolicyStatusSummary(pendingFromAnyPeer, isSyncPending: true)
                == "Active: Any online device in your Tailscale network. Updating…"
        )
        let pendingFromNil = TailscalePolicyEditorState(
            allowsOtherPeers: true,
            mode: .anyPeer,
            filterText: "",
            activePolicy: nil
        )
        #expect(
            tailscalePolicyStatusSummary(pendingFromNil, isSyncPending: true)
                == "Active: Your account only. Updating policy..."
        )
    }
}

@MainActor
private func connectGuestUnderAnyPeer(
    controller: HostSessionController,
    guestClient: ClientQuicTransport,
    hostPublicKey: NoisePublicKey
) async throws -> UInt16 {
    let relayPort = try #require(await controller.tailnetRelayServer?.boundPort)
    await controller.selectTailscalePolicyMode(.anyPeer)
    _ = try await guestClient.connect(host: "127.0.0.1", port: relayPort, hostPublicKey: hostPublicKey)
    try await waitUntilMain { controller.isSharingBadgeVisible }
    return relayPort
}

private func assertGuestDenied(
    client: ClientQuicTransport,
    relayPort: UInt16,
    hostPublicKey: NoisePublicKey
) async throws {
    let deniedError = NetworkAdapterError.tailscalePeerDenied("remote Tailscale peer denied by host policy")
    await #expect(throws: deniedError) {
        _ = try await client.connect(host: "127.0.0.1", port: relayPort, hostPublicKey: hostPublicKey)
    }
}

private let anyDeviceLine = "Active: Any online device in your Tailscale network. Updating…"

@MainActor
private func renderRemoteAccessText(
    on controller: HostSessionController,
    expecting expected: String...
) throws -> VisibleText {
    try visibleText(
        of: VStack(alignment: .leading, spacing: 8) {
            RemoteAccessPane(controller: controller).sections
        }
        .frame(width: 640),
        expecting: expected
    )
}

@MainActor
private func renderAccessGroupText(
    on controller: HostSessionController,
    expecting expected: String...
) throws -> VisibleText {
    try visibleText(
        of: VStack(alignment: .leading, spacing: 8) {
            AccessGroup(controller: controller, loginName: "owner@example.com")
        }
        .frame(width: 640),
        expecting: expected
    )
}

@MainActor
private func startBoundedMainAction(
    timeout: Duration,
    action: @escaping @MainActor () async -> Void
) async -> (completed: Bool, task: Task<Void, Never>) {
    let completed = Mutex(false)
    let task = Task { @MainActor in
        await action()
        completed.withLock { $0 = true }
    }
    let deadline = ContinuousClock.now + timeout
    while ContinuousClock.now < deadline {
        if completed.withLock({ $0 }) {
            await task.value
            return (true, task)
        }
        try? await Task.sleep(for: .milliseconds(10))
    }
    return (completed.withLock { $0 }, task)
}

private func assertTailscalePolicyEditorInvariants(_ state: TailscalePolicyEditorState) {
    if state.allowsOtherPeers == false {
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
) throws -> (HostSessionController, HostFakeTailnetDriver) {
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
    let controller = try HostSessionController(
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
    return (controller, driver)
}
