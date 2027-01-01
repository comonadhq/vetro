import CoreProtocol
import CryptoNoise
import Foundation
import Network
import NetworkAdapters
import SwiftUI
import Synchronization
import Testing
import TransportCore
@testable import VetroClient

extension MacSwitchTests {
    @Test("The end of a local Session counts as an answer on this network [control:switch-local-answer]")
    func localSessionCountsAsAnAnswer() async throws {
        let transports = try ["Home Mac", "Work Mac"].map { try GatedCloseSessionTransport(hostName: $0) }
        try await withTwoMacs(transports) { rig in
            #expect(rig.store.firstScreen.localAnswers.isEmpty)
            await rig.store.switchMac(to: rig.work)
            try await rig.waitUntilConnected(to: rig.work)
            #expect(rig.store.macChoices.first { $0.id == rig.home.publicKeyHex }?.canSwitch == true)
            rig.store.firstScreen.localAnswers = [:]
            #expect(rig.store.macChoices.first { $0.id == rig.home.publicKeyHex }?.canSwitch == false)
        }
    }

    @Test("A Mac that ended the Session itself says why it cannot be chosen [control:switch-closed-mac]", arguments: [
        (RevokeSessionReason.hostQuit, "No Answer"),
        (.hostStopped, "No Answer"),
        (.peerRevoked, "Refused"),
        (.policyDenied, "Refused"),
        (.sessionPreempted, "Ready")
    ])
    func macThatClosedCannotBeChosen(reason: RevokeSessionReason, state: String) async throws {
        let phone = try await SessionPhone.start()
        let store = phone.store
        try await store.connect(to: phone.studio)
        try await phone.wait("the first Session") { store.connectionState.isConnected }
        try await phone.receive(.revokeSession(reason: reason))
        try await phone.wait("the end") { store.endedSession != nil }
        #expect(store.macState(of: phone.studio) == .known(.awake, battery: nil))

        await store.switchMac(to: phone.laptop)
        try await phone.wait("the second Session") {
            store.macOfSession?.publicKeyHex == phone.laptop.publicKeyHex
        }
        let studio = try #require(store.macChoices.first { $0.id == phone.studio.publicKeyHex })
        #expect(studio.canSwitch == (state == "Ready"))
        #expect(String(localized: studio.state) == state)
        await phone.stop()
    }

    @Test(
        "A Mac that refused this device cannot be chosen until it accepts it again [control:switch-refused-mac]",
        arguments: [RevokeSessionReason.peerRevoked, .policyDenied]
    )
    func macThatRefusedCannotBeChosen(reason: RevokeSessionReason) async throws {
        let phone = try await SessionPhone.start()
        let store = phone.store
        store.setDiscoveredHostsForTesting([DiscoveredLocalHost(
            serviceName: "Studio Mac",
            domain: "local.",
            hostPublicKeyFingerprint: String(phone.studio.publicKeyHex.prefix(16)),
            port: 47800,
            endpoint: .hostPort(host: "127.0.0.1", port: 47800)
        )])
        func chooses(_ canSwitch: Bool) async throws {
            await store.switchMac(to: phone.laptop)
            try await phone.wait("the second Mac") { store.macOfSession?.publicKeyHex == phone.laptop.publicKeyHex }
            let studio = try #require(store.macChoices.first { $0.id == phone.studio.publicKeyHex })
            #expect(studio.canSwitch == canSwitch)
            #expect(String(localized: studio.state) == (canSwitch ? "Ready" : "Refused"))
        }
        func opensStudio() async throws {
            try await store.connect(
                to: phone.studio,
                preferredRoute: phone.studio.localNetworkRoute,
                replacePendingConnect: true
            )
            try await phone.wait("the first Mac") { store.macOfSession?.publicKeyHex == phone.studio.publicKeyHex }
        }
        try await opensStudio()
        try await phone.receive(.revokeSession(reason: reason))
        try await phone.wait("the end") { store.endedSession != nil }
        try await chooses(false)
        try await opensStudio()
        try await chooses(true)
        await phone.stop()
    }

    @Test("A Mac that said it sleeps stays asleep after a change [control:switch-after-sleep]")
    func sleepingMacStaysAsleep() async throws {
        let transports = try ["Home Mac", "Work Mac"].map { try GatedCloseSessionTransport(hostName: $0) }
        try await withTwoMacs(transports) { rig in
            rig.store.handleIncomingPowerActionResult(
                PowerActionResult(requestID: UUID(), action: .sleep, status: .done),
                token: rig.store.activeSessionToken
            )
            await rig.store.switchMac(to: rig.work)
            try await rig.waitUntilConnected(to: rig.work)
            #expect(rig.store.firstScreen.facts[rig.home.publicKeyHex]?.condition == .asleep)
        }
    }

    @Test("With no Session, Switch Mac opens the chosen Mac and asks nothing more [control:switch-with-no-session]")
    func switchWithNoSessionOpensTheMac() async throws {
        let transports = try ["Home Mac", "Work Mac"].map { try GatedCloseSessionTransport(hostName: $0) }
        try await withTwoMacs(transports) { rig in
            await rig.store.disconnect(reason: "test")
            let root = WorkspaceRootView(store: rig.store, observesHardwareInput: false)
            root.openHome(of: FunctionHit(function: .macSound, mac: rig.work, block: nil))
            #expect(rig.store.firstScreen.wanted?.target == .function(.macSound))
            root.openHome(of: FunctionHit(function: .switchMac, mac: rig.work, block: nil))
            #expect(rig.store.firstScreen.wanted == nil)
            try await rig.waitUntilConnected(to: rig.work)
        }
    }

    @Test(
        "The word in the search stays after Cancel, and a Session clears it [control:first-screen-word]",
        .enabled(if: FullRun.isOn)
    )
    func searchKeepsItsWordAfterCancel() async throws {
        let transports = try [false, true, false].map {
            try GatedCloseSessionTransport(hostName: "Mac", pauseWelcome: $0)
        }
        try await withTwoMacs(transports) { rig in
            let store = rig.store
            await store.disconnect(reason: "test")
            try await TestWindowLease.withWindow(frame: CGRect(x: 0, y: 0, width: 402, height: 874)) { window in
                let root = UIHostingController(rootView: WorkspaceRootView(store: store, firstScreenQuery: "zzz"))
                window.rootViewController = root
                window.makeKeyAndVisible()
                @MainActor func waitForText(_ text: String) async throws {
                    try await waitForClientCondition(label: text) {
                        (try? recognizedText(in: root.view).contains(text)) == true
                    }
                }
                try await waitForText("No Results")

                await store.switchMac(to: rig.work)
                try await waitForText("Connecting to Work Mac")
                let attempt = try #require(store.pendingConnectAttempt)
                await store.cancelPendingConnect(token: attempt.token)
                try await waitForText("No Results")

                await store.switchMac(to: rig.work)
                try await rig.waitUntilConnected(to: rig.work)
                try await waitForClientCondition(label: "the Mac picture") { store.deviceDisplay.fit != nil }
                await store.disconnect(reason: "test")
                try await waitForText("Home Mac")
                #expect(try !recognizedText(in: root.view).contains("No Results"))
            }
        }
    }
}
