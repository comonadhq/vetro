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
            await store.tapOnScreenKey(scancode: MacKeycodeMap.keyC)?.value

            let events = await transport.sentInputEvents
            #expect(events == [
                .key(scancode: 0x36, isDown: true, modifiers: [.command]),
                .key(scancode: MacKeycodeMap.keyC, isDown: true, modifiers: [.command], names: .usLabel),
                .key(scancode: MacKeycodeMap.keyC, isDown: false, modifiers: [.command], names: .usLabel)
            ])
        } catch {
            await transport.resumeFirstInput()
            await store.disconnect(reason: "test failed")
            throw error
        }
        await store.disconnect(reason: "test complete")
    }

    @Test("Queued repeat drops if initial key-down dropped before same-revision presentation recovery")
    func queuedRepeatDropsWhenInitialKeyDownDroppedBeforeRecovery() async throws {
        let suiteName = "vetro.test.toolbar.repeat-after-initial-drop.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let fixture = try await makeConnectedToolbarStore(defaults: defaults, pauseFirstInput: true)
        let store = fixture.store
        let transport = fixture.transport
        do {
            try #require(store.readyInputSurfaceRevision == 1)

            let pauseTask = try #require(store.enqueuePhysicalKeyDown(hidUsageCode: 0x05, modifiers: []))
            await transport.waitUntilFirstInputPaused()
            let initialATask = try #require(store.enqueuePhysicalKeyDown(hidUsageCode: 0x04, modifiers: []))

            let recoverPayload = try ControlMessage.setInputEnabled(true).encode()
            let recoverFrame = try WireFrame(channel: .control, payload: recoverPayload)
            let recoverEntry = OutboundFrameEntry.control(recoverFrame) { _ in
                store.displayFocusState.pendingRequestID = nil
            }
            let recoverTask = try #require(
                store.enqueueOrderedFrames([recoverEntry], transport: transport, token: store.activeSessionToken)
            )
            let repeatATask = try #require(store.enqueuePhysicalKeyDown(hidUsageCode: 0x04, modifiers: []))

            store.displayFocusState.pendingRequestID = UUID()
            await transport.resumeFirstInput()
            await pauseTask.value
            await initialATask.value
            await recoverTask.value
            await repeatATask.value

            await store.handlePhysicalKeyUp(hidUsageCode: 0x04, modifiers: [])

            let events = await transport.sentInputEvents
            #expect(events == [
                .key(scancode: MacKeycodeMap.keyB, isDown: true, modifiers: [])
            ])
        } catch {
            await transport.resumeFirstInput()
            await store.disconnect(reason: "test failed")
            throw error
        }
        await store.disconnect(reason: "test complete")
    }
}
