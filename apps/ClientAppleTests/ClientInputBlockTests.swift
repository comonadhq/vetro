import CoreProtocol
import Foundation
import Testing
@testable import VetroClient

@Suite("Client Input Block Reasons", .serialized)
@MainActor
struct ClientInputBlockTests {
    @Test("A blocked key press brings the reason back until the Mac accepts input [control:client-input-block-notice]")
    func blockedKeyPressBringsTheReasonBack() async throws {
        let (store, transport) = try await ClientCareTestSupport.makeConnectedCareStore()
        #expect(store.inputBlockReason == nil)

        try await ClientCareTestSupport.enqueueControl(.inputBlock(.passwordField), on: transport)
        try await ClientCareTestSupport.waitUntilCareCondition { store.inputBlockReason == .passwordField }
        store.dismissInputBlockNotice()
        #expect(store.visibleInputBlock == nil)

        await store.tapOnScreenKey(scancode: 4)?.value
        #expect(store.visibleInputBlock == .passwordField)

        try await ClientCareTestSupport.enqueueControl(.inputBlock(nil), on: transport)
        try await ClientCareTestSupport.waitUntilCareCondition { store.inputBlockReason == nil }
        #expect(store.visibleInputBlock == nil)

        await store.disconnect(reason: "test complete")
    }

    @Test("A Host that gives no reason still names View-Only and a locked screen")
    func hostWithoutReasonsStillNamesTheState() async throws {
        let (store, transport) = try await ClientCareTestSupport.makeConnectedCareStore()

        try await ClientCareTestSupport.enqueueControl(.setInputEnabled(false), on: transport)
        try await ClientCareTestSupport.waitUntilCareCondition { store.inputBlockReason == .viewOnly }

        try await ClientCareTestSupport.enqueueControl(.inputBlock(.accessibilityMissing), on: transport)
        try await ClientCareTestSupport.waitUntilCareCondition { store.inputBlockReason == .accessibilityMissing }

        let locked = HostLockStatePayload(
            isScreenLocked: true,
            isRemoteUnlockEnabled: false,
            isRemoteUnlockConfigured: false
        )
        try await ClientCareTestSupport.enqueueControl(.hostLockState(locked), on: transport)
        try await ClientCareTestSupport.waitUntilCareCondition { store.inputBlockReason == .screenLocked }

        await store.disconnect(reason: "test complete")
        #expect(store.inputBlockReason == nil)
    }
}
