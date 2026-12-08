import CoreProtocol
import Foundation
import Testing
@testable import VetroClient

@MainActor
extension KeyboardToolbarTests {
    @Test("Dropped repeat key-down during presentation loss keeps Host-held key tracked for key-up")
    func droppedRepeatKeyDownDuringPresentationLossStillReleasesOnKeyUp() async throws {
        let suiteName = "vetro.test.toolbar.repeat-drop.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let fixture = try await makeConnectedToolbarStore(defaults: defaults, pauseFirstInput: true)
        let store = fixture.store
        let transport = fixture.transport
        do {
            try #require(store.readyInputSurfaceRevision == 1)

            let firstTask = try #require(store.enqueuePhysicalKeyDown(hidUsageCode: 0x04, modifiers: []))
            await transport.waitUntilFirstInputPaused()
            let repeatTask = try #require(store.enqueuePhysicalKeyDown(hidUsageCode: 0x04, modifiers: []))

            store.displayFocusState.pendingRequestID = UUID()
            await transport.resumeFirstInput()
            await firstTask.value
            await repeatTask.value

            store.displayFocusState.pendingRequestID = nil
            await store.handlePhysicalKeyUp(hidUsageCode: 0x04, modifiers: [])

            let events = await transport.sentInputEvents
            #expect(events == [
                .key(scancode: MacKeycodeMap.keyA, isDown: true, modifiers: []),
                .key(scancode: MacKeycodeMap.keyA, isDown: false, modifiers: [])
            ])
        } catch {
            await transport.resumeFirstInput()
            await store.disconnect(reason: "test failed")
            throw error
        }
        await store.disconnect(reason: "test complete")
    }

    @Test("Dropping queued left Command keeps Command flag while right Command stays held")
    func droppedLeftCommandPreservesCommandModifierWhileRightCommandHeld() async throws {
        let suiteName = "vetro.test.toolbar.sibling-cmd.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let fixture = try await makeConnectedToolbarStore(defaults: defaults, pauseFirstInput: true)
        let store = fixture.store
        let transport = fixture.transport
        do {
            try #require(store.readyInputSurfaceRevision == 1)

            let rightCmdTask = try #require(store.enqueuePhysicalKeyDown(hidUsageCode: 0xE7, modifiers: [.command]))
            await transport.waitUntilFirstInputPaused()
            let leftCmdTask = try #require(store.enqueuePhysicalKeyDown(hidUsageCode: 0xE3, modifiers: [.command]))

            store.displayFocusState.pendingRequestID = UUID()
            await transport.resumeFirstInput()
            await rightCmdTask.value
            await leftCmdTask.value

            store.displayFocusState.pendingRequestID = nil
            await store.tapOnScreenKey(scancode: MacKeycodeMap.keyC)

            let events = await transport.sentInputEvents
            #expect(events == [
                .key(scancode: 0x36, isDown: true, modifiers: [.command]),
                .key(scancode: MacKeycodeMap.keyC, isDown: true, modifiers: [.command]),
                .key(scancode: MacKeycodeMap.keyC, isDown: false, modifiers: [.command])
            ])
        } catch {
            await transport.resumeFirstInput()
            await store.disconnect(reason: "test failed")
            throw error
        }
        await store.disconnect(reason: "test complete")
    }
}
