import Foundation
import SwiftUI
import Testing
@testable import VetroClient

@Suite("A phone that locks while it connects", .serialized, .timeLimit(.minutes(1)))
@MainActor
struct LockDuringConnectionTests {
    @Test(
        "App Lock closes a new connection and does not hold it for the unlock [control:locked-phone-closes]",
        arguments: [ScenePhase.inactive, .background]
    )
    func lockClosesTheNewConnection(phase: ScenePhase) async throws {
        let transport = RecordingRouteTransport(holdNextConnect: true)
        let harness = try await PlanHarness.make(mode: .selfBuilt, transport: transport)
        let store = harness.store
        #expect(store.faceIDLockController.enableLock())
        let connecting = Task { try? await store.connect(to: harness.book) }
        await transport.waitForConnectEntry()

        await store.handleScenePhaseChange(phase)
        await store.handleScenePhaseChange(.active)
        #expect(store.faceIDLockController.isLocked)
        await transport.releaseHeldConnect()
        await connecting.value

        #expect(await transport.closeCount > 0)
        #expect(await transport.sentFrames.isEmpty)
        #expect(!store.connectionState.isConnected)
    }
}
