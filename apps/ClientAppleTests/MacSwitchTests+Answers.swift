import CoreProtocol
import CryptoNoise
import Foundation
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
}
