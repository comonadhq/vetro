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
        let letter = try #require(MacKeyboardView.layout(.block, layer: .base).flatMap(\.rows).flatMap(\.self).first)
        let keyboard = KeyboardTouchController(store: store)
        for key in [letter, MacKeyboardView.Key(role: .system(.missionControl)), .init(role: .modifier(.command))] {
            store.dismissInputBlockNotice()
            #expect(store.visibleInputBlock == nil)
            keyboard.activate(key)
            #expect(store.visibleInputBlock == .passwordField, "\(key.id)")
        }
        store.dismissInputBlockNotice()
        await store.triggerShortcut(.copy)
        #expect(store.visibleInputBlock == .passwordField)

        try await ClientCareTestSupport.enqueueControl(.inputBlock(nil), on: transport)
        try await ClientCareTestSupport.waitUntilCareCondition { store.inputBlockReason == nil }
        #expect(store.visibleInputBlock == nil)

        await store.disconnect(reason: "test complete")
    }

    @Test("A tap on Command during View-Only does not wait for the next letter [control:client-view-only-modifier]")
    func viewOnlyKeepsNoTappedModifier() async throws {
        let (store, transport) = try await ClientCareTestSupport.makeConnectedCareStore()
        try await ClientCareTestSupport.waitUntilCareCondition { store.readyInputSurfaceRevision != nil }
        store.toggleOnScreenModifier(.command)
        #expect(store.keyboardForwarder.onScreenModifiers == [.command])
        store.toggleOnScreenModifier(.command)

        try await ClientCareTestSupport.enqueueControl(.setInputEnabled(false), on: transport)
        try await ClientCareTestSupport.waitUntilCareCondition { store.inputBlockReason == .viewOnly }
        store.toggleOnScreenModifier(.command)
        #expect(store.keyboardForwarder.onScreenModifiers.isEmpty)
        await store.disconnect(reason: "test complete")
    }

    @Test("A display that fails after a stop on the Mac still names the stop [control:client-stop-reason-stays]")
    func failedDisplayKeepsTheStopReason() async throws {
        let (store, transport) = try await ClientCareTestSupport.makeConnectedCareStore()
        try await ClientCareTestSupport.enqueueControl(.inputBlock(.sharingStopped), on: transport)
        try await ClientCareTestSupport.waitUntilCareCondition { store.inputBlockReason == .sharingStopped }
        store.dismissInputBlockNotice()

        try await ClientCareTestSupport.enqueueControl(
            .surfaceChanged(.unavailable(.captureFailed)),
            on: transport
        )
        try await ClientCareTestSupport.waitUntilCareCondition { store.visibleInputBlock == .sharingStopped }

        #expect(store.displayFocusState.surfaceNoticeBanner == nil)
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
