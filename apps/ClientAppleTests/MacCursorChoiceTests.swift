import CoreGraphics
import CoreProtocol
import Foundation
import NetworkAdapters
import Testing
import TransportCore
@testable import VetroClient

@Suite("The Phone Chooses if the Mac Cursor Is in the Picture", .serialized, .timeLimit(.minutes(1)))
@MainActor
struct MacCursorChoiceTests {
    @Test("Only a change of the model sends a new choice [control:client-mac-cursor]")
    func onlyTheModelSendsAChoice() async throws {
        let fixture = try await makeDisplayFocusClientFixture()
        defer { Task { await fixture.store.disconnect(reason: "test complete") } }
        let atTheStart = await choices(of: fixture.transport.sentControlMessages)

        for tool in [ScreenTool.split, .keyboard, .windows] {
            fixture.store.selectScreenTool(tool)
        }
        await fixture.store.sendQueueTail?.value
        let afterOtherTools = await choices(of: fixture.transport.sentControlMessages)
        fixture.store.selectScreenTool(.touch)
        await fixture.store.sendQueueTail?.value

        #expect(Set(atTheStart) == [true])
        #expect(afterOtherTools == atTheStart)
        #expect(await choices(of: fixture.transport.sentControlMessages) == atTheStart + [false])
    }

    @Test("A Mac that cannot choose gets no message [control:client-mac-cursor-older]")
    func olderMacGetsNoMessage() async throws {
        let fixture = try await makeDisplayFocusClientFixture(features: .v1Baseline.subtracting(.macCursorChoice))
        defer { Task { await fixture.store.disconnect(reason: "test complete") } }

        fixture.store.selectScreenTool(.touch)
        await fixture.store.sendQueueTail?.value

        #expect(await choices(of: fixture.transport.sentControlMessages).isEmpty)
    }

    @Test("In View-Only, a finger on the picture also hides the arrow [control:client-arrow-view-only]")
    func viewOnlyHidesTheArrow() async throws {
        let fixture = try await makeDisplayFocusClientFixture(inputEnabled: false)
        let store = fixture.store
        defer { Task { await store.disconnect(reason: "test complete") } }
        store.applyScreenSetup(ScreenSetup(model: .touch, view: .split, isKeyboardShown: false))
        let trackpad = TrackpadControlUIView(store: store)
        trackpad.frame = CGRect(x: 0, y: 0, width: 200, height: 120)
        let picture = IndirectPointerCaptureUIView(store: store, isRelativeTrackpadModeActive: false)
        picture.frame = CGRect(x: 0, y: 0, width: 320, height: 180)

        trackpad.touchesBegan([SyntheticDirectTouch(location: CGPoint(x: 50, y: 50))], with: nil)
        let onTheTrackpad = store.cursorState.pointerMover
        picture.touchesBegan([SyntheticDirectTouch(location: CGPoint(x: 90, y: 90))], with: nil)

        #expect([onTheTrackpad, store.cursorState.pointerMover] == [.trackpad, .picture])
        #expect(await fixture.transport.sentSurfaceInputs.isEmpty)
    }

    @Test("A Session that comes back gets the choice again [control:client-mac-cursor-failover]")
    func returnedSessionGetsTheChoice() async throws {
        let harness = try await SessionEndHarness.make()
        harness.store.selectScreenTool(.touch)
        await harness.transport.triggerDrop()
        try await waitUntilFailoverCondition {
            harness.transports.get().count == 2 && harness.store.connectionState.isConnected
        }
        let returned = try #require(harness.transports.get().last)
        try await waitUntilFailoverCondition {
            await !choices(of: returned.sentFrames.compactMap { try? ControlMessage.decode($0.payload) }).isEmpty
        }

        let sent = await returned.sentFrames.compactMap { try? ControlMessage.decode($0.payload) }
        #expect(Set(choices(of: sent)) == [false])
        await harness.disconnect()
    }

    private func choices(of messages: [ControlMessage]) -> [Bool] {
        messages.compactMap { message in
            guard case let .setMacCursorShown(isShown) = message else {
                return nil
            }
            return isShown
        }
    }
}
