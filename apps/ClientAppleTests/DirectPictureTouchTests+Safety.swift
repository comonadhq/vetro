import CoreGraphics
import CoreProtocol
import Foundation
import Testing
import UIKit
@testable import VetroClient

extension DirectPictureTouchTests {
    @Test("Drag lift move obeys send-time focus check", arguments: TouchedMac.allCases)
    func dragLiftMoveObeysFocusCheck(mac: TouchedMac) async throws {
        let (store, transport) = try await makeConnectedStore(mac: mac, pauseFirstInput: true)
        defer { Task { await store.disconnect(reason: "test complete") } }

        let view = IndirectPointerCaptureUIView(store: store)
        view.frame = CGRect(x: 0, y: 0, width: 320, height: 180)
        let finger = SyntheticDirectTouch(location: CGPoint(x: 40, y: 90))
        view.touchesBegan([finger], with: nil)
        try mac.saysThatTheThingMoves(to: store)
        finger.location = CGPoint(x: 120, y: 90)
        view.touchesMoved([finger], with: nil)
        #expect(store.pictureTouchEngine.isDragging)
        await transport.waitUntilFirstInputPaused()

        finger.location = CGPoint(x: 280, y: 90)
        view.touchesEnded([finger], with: nil)
        store.updateWorkspaceFocus(false)
        await transport.resumeFirstInput()
        await store.sendQueueTail?.value

        let sent = await transport.sentInputEvents
        let reachedLiftPoint = sent.contains { event in
            if case let .pointerMove(x, _) = event {
                return x > 0.8
            }
            return false
        }
        #expect(reachedLiftPoint == false)
    }

    @Test(
        "Fast drag button-up stays on the drag surface revision before down dispatches",
        arguments: TouchedMac.allCases
    )
    func dragButtonUpUsesDragSurfaceRevision(mac: TouchedMac) async throws {
        let (store, transport) = try await makeConnectedStore(mac: mac, pauseFirstInput: true)
        defer { Task { await store.disconnect(reason: "test complete") } }

        store.enqueueInputEvents([.pointerMove(normalizedX: 0.1, normalizedY: 0.1)])
        await transport.waitUntilFirstInputPaused()

        try await switchToDisplaySurfaceRevision(2, store: store, transport: transport)

        let view = IndirectPointerCaptureUIView(store: store)
        view.frame = CGRect(x: 0, y: 0, width: 320, height: 180)
        let finger = SyntheticDirectTouch(location: CGPoint(x: 40, y: 90))
        view.touchesBegan([finger], with: nil)
        try mac.saysThatTheThingMoves(to: store)
        finger.location = CGPoint(x: 120, y: 90)
        view.touchesMoved([finger], with: nil)
        finger.location = CGPoint(x: 200, y: 90)
        view.touchesEnded([finger], with: nil)

        await transport.resumeFirstInput()
        await store.sendQueueTail?.value

        let inputs = await transport.sentSurfaceInputs
        let downInput = inputs.first {
            if case .pointerButton(.left, true, _, _) = $0.event {
                return true
            }
            return false
        }
        let upInput = inputs.first {
            if case .pointerButton(.left, false, _, _) = $0.event {
                return true
            }
            return false
        }
        #expect(downInput?.surfaceRevision == 2)
        #expect(upInput?.surfaceRevision == 2)
    }

    @Test(
        "Drag lift during pending same-revision surface sync still sends button-up without lift move",
        arguments: TouchedMac.allCases
    )
    func dragLiftDuringPendingSurfaceSyncStillReleasesButton(mac: TouchedMac) async throws {
        let (store, transport) = try await makeConnectedStore(mac: mac, pauseFirstInput: false)
        defer { Task { await store.disconnect(reason: "test complete") } }

        let view = IndirectPointerCaptureUIView(store: store)
        view.frame = CGRect(x: 0, y: 0, width: 320, height: 180)
        let finger = SyntheticDirectTouch(location: CGPoint(x: 40, y: 90))
        view.touchesBegan([finger], with: nil)
        try mac.saysThatTheThingMoves(to: store)
        finger.location = CGPoint(x: 120, y: 90)
        view.touchesMoved([finger], with: nil)
        await store.sendQueueTail?.value

        store.displayFocusState.pendingRequestID = UUID()
        #expect(store.readyInputSurfaceRevision == nil)

        finger.location = CGPoint(x: 280, y: 90)
        view.touchesEnded([finger], with: nil)
        await store.sendQueueTail?.value

        let inputs = await transport.sentSurfaceInputs
        let reachedLiftPoint = inputs.contains { input in
            if case let .pointerMove(x, _) = input.event {
                return x > 0.8
            }
            return false
        }
        let upInput = inputs.first {
            if case .pointerButton(.left, false, _, _) = $0.event {
                return true
            }
            return false
        }
        #expect(reachedLiftPoint == false)
        #expect(upInput?.surfaceRevision == 1)
        guard case let .pointerButton(.left, false, upX, upY) = upInput?.event else {
            Issue.record("Expected left button release, got \(String(describing: upInput))")
            return
        }
        #expect(abs(upX - 0.375) < 0.01)
        #expect(abs(upY - 0.5) < 0.01)
        #expect(abs(store.cursorState.normalizedPosition.x - 0.375) < 0.01)
    }

    @Test("Queued drag lift blocked before send still releases at the last dispatched coordinate")
    func queuedDragLiftBlockedBeforeSendReleasesAtLastDispatchedCoordinate() async throws {
        let (store, transport) = try await makeConnectedStore(pauseFirstInput: true)
        defer { Task { await store.disconnect(reason: "test complete") } }

        store.enqueueInputEvents([
            .pointerButton(button: .left, isDown: true, normalizedX: 0.375, normalizedY: 0.5)
        ])
        await transport.waitUntilFirstInputPaused()

        store.enqueueInputEvents([.pointerMove(normalizedX: 0.875, normalizedY: 0.5)])
        store.enqueueButtonReleases(
            [.pointerButton(button: .left, isDown: false, normalizedX: 0.875, normalizedY: 0.5)],
            preferredSurfaceRevision: 1
        )
        store.displayFocusState.pendingRequestID = UUID()
        await transport.resumeFirstInput()
        await store.sendQueueTail?.value

        let inputs = await transport.sentSurfaceInputs
        let upInput = inputs.first {
            if case .pointerButton(.left, false, _, _) = $0.event {
                return true
            }
            return false
        }
        guard case let .pointerButton(.left, false, upX, upY) = upInput?.event else {
            Issue.record("Expected left button release on paused transport, got \(inputs)")
            return
        }
        #expect(abs(upX - 0.375) < 0.01)
        #expect(abs(upY - 0.5) < 0.01)
    }

    @Test(
        "Forwarded button release updates last dispatched pointer coordinate for later blocked cleanup",
        arguments: TouchedMac.allCases
    )
    func forwardedButtonReleaseUpdatesLastDispatchedPointerPosition(mac: TouchedMac) async throws {
        let (store, transport) = try await makeConnectedStore(mac: mac, pauseFirstInput: false)
        defer { Task { await store.disconnect(reason: "test complete") } }

        let view = IndirectPointerCaptureUIView(store: store)
        view.frame = CGRect(x: 0, y: 0, width: 320, height: 180)
        let finger = SyntheticDirectTouch(location: CGPoint(x: 40, y: 90))
        view.touchesBegan([finger], with: nil)
        try mac.saysThatTheThingMoves(to: store)
        finger.location = CGPoint(x: 120, y: 90)
        view.touchesMoved([finger], with: nil)
        let size = view.bounds.size
        await store.handleIndirectPointerBegan(location: CGPoint(x: 120, y: 90), in: size, buttons: [.right])
        await store.handleIndirectPointerEnded(location: CGPoint(x: 200, y: 90), in: size, remainingButtons: [])

        store.displayFocusState.pendingRequestID = UUID()
        finger.location = CGPoint(x: 280, y: 90)
        view.touchesEnded([finger], with: nil)
        await store.sendQueueTail?.value

        let inputs = await transport.sentSurfaceInputs
        let leftUp = inputs.first {
            if case .pointerButton(.left, false, _, _) = $0.event {
                return true
            }
            return false
        }
        guard case let .pointerButton(.left, false, upX, upY) = leftUp?.event else {
            Issue.record("Expected left button release, got \(inputs)")
            return
        }
        #expect(abs(upX - 0.625) < 0.01)
        #expect(abs(upY - 0.5) < 0.01)
    }

    @Test("Surface fallback suppresses in-flight direct tap and two-finger scroll before replacement surface")
    func surfaceFallbackSuppressesInFlightDirectTapAndScroll() async throws {
        let (store, transport) = try await makeConnectedStore(pauseFirstInput: false)
        defer { Task { await store.disconnect(reason: "test complete") } }

        let view = IndirectPointerCaptureUIView(store: store)
        view.frame = CGRect(x: 0, y: 0, width: 320, height: 180)

        let tapFinger = SyntheticDirectTouch(location: CGPoint(x: 160, y: 90))
        view.touchesBegan([tapFinger], with: nil)
        try await switchToDisplaySurfaceRevision(2, store: store, transport: transport)
        view.touchesEnded([tapFinger], with: nil)
        await store.sendQueueTail?.value
        #expect(await !transport.sentSurfaceInputs.contains { $0.surfaceRevision == 2 })

        let s1 = SyntheticDirectTouch(location: CGPoint(x: 140, y: 90))
        let s2 = SyntheticDirectTouch(location: CGPoint(x: 180, y: 90))
        view.touchesBegan([s1, s2], with: nil)
        s1.location = CGPoint(x: 140, y: 120)
        s2.location = CGPoint(x: 180, y: 120)
        view.touchesMoved([s1, s2], with: nil)
        await store.sendQueueTail?.value

        try await switchToDisplaySurfaceRevision(3, store: store, transport: transport)
        s1.location = CGPoint(x: 140, y: 160)
        s2.location = CGPoint(x: 180, y: 160)
        view.touchesMoved([s1, s2], with: nil)
        view.touchesEnded([s1, s2], with: nil)
        await store.sendQueueTail?.value
        #expect(await !transport.sentSurfaceInputs.contains { $0.surfaceRevision == 3 })
    }
}

private extension DirectPictureTouchTests {
    func switchToDisplaySurfaceRevision(
        _ revision: UInt64,
        store: WorkspaceStore,
        transport: GatedOrderTransport
    ) async throws {
        let info = try DisplaySurfaceInfo(
            displayID: UInt32(revision),
            isVirtual: false,
            aspect: nil,
            width: 320,
            height: 180,
            scaleFactor: 2
        )
        try await transport.enqueueInbound(
            TestVideoEncoderHelper.makeDisplaySurfaceWireFrame(info: info, surfaceRevision: revision)
        )
        try await transport.enqueueInbound(
            TestVideoEncoderHelper.makeVideoWireFrame(
                surfaceRevision: revision,
                sequence: UInt64(90 + revision),
                isKeyframe: true
            )
        )
        let deadline = ContinuousClock.now + .seconds(2)
        while store.readyInputSurfaceRevision != revision {
            if ContinuousClock.now >= deadline {
                Issue.record("Timed out waiting for surface revision \(revision)")
                return
            }
            try await Task.sleep(for: .milliseconds(5))
        }
        #expect(store.readyInputSurfaceRevision == revision)
    }
}
