import AVFoundation
import CoreProtocol
import Foundation
import SwiftUI
import Testing
import TransportCore
import UIKit
@testable import VetroClient

@Suite("ClientApple Display Switcher, Vetro Display, and Focus Window Tests")
@MainActor
struct ClientDisplayAndFocusTests {
    @Test("Displays update live, selectDisplay fences A vs B, and resyncs [control:vd-client-switch-sync]")
    func displaysUpdateNonOptimisticSwitchSupersededFenceAndResync() async throws {
        let fixture = try await makeDisplayFocusClientFixture(surfaceRequestTimeout: .milliseconds(80))
        let store = fixture.store
        defer { Task { await store.disconnect(reason: "test end") } }

        let third = DisplayDescriptor(id: 3, name: "External", width: 640, height: 360, scaleFactor: 1)
        let displaysPayload = try ControlMessage.displaysUpdated([
            fixture.primaryDisplay,
            fixture.secondaryDisplay,
            third
        ]).encode()
        try await fixture.transport.enqueueInbound(WireFrame(channel: .control, payload: displaysPayload))
        try await waitForClientCondition {
            if case let .connected(_, displays, _) = store.connectionState {
                return displays.count == 3
            }
            return false
        }

        await store.selectDisplay(2)
        #expect(store.activeDisplayID == 1)
        #expect(store.readyInputSurfaceRevision == nil)
        let reqA = try #require(store.displayFocusState.pendingRequestID)

        await store.selectDisplay(3)
        let reqB = try #require(store.displayFocusState.pendingRequestID)
        #expect(reqB != reqA)

        let staleInfo = try makeDisplayInfo(id: 2, width: 640, height: 360)
        try await fixture.transport.enqueueInbound(TestVideoEncoderHelper.makeDisplaySurfaceWireFrame(
            info: staleInfo, surfaceRevision: 2, requestID: reqA
        ))
        try await waitUntilEarlierFramesHandled(on: fixture.transport, pingTimestamp: 901)
        #expect(store.displayFocusState.pendingRequestID == reqB)
        #expect(store.activeDisplayID == 1)

        let finalInfo = try makeDisplayInfo(id: 3, width: 640, height: 360)
        try await enqueueSurfaceAndKeyframe(on: fixture.transport, info: finalInfo, revision: 3, requestID: reqB)
        try await waitForClientCondition { store.activeDisplayID == 3 && store.readyInputSurfaceRevision == 3 }

        try await verifyWriteFailureAndTimeoutResync(store: store, transport: fixture.transport, info: finalInfo)
    }

    @Test("Vetro Display toggles live between viewport and 16:10 Retina [control:vd-client-virtual-mode]")
    func virtualDisplayToggleLiveAspectAndRejectionHandling() async throws {
        let fixture = try await makeDisplayFocusClientFixture()
        let store = fixture.store
        defer { Task { await store.disconnect(reason: "test end") } }

        let viewport = try ViewportPixels(width: 2532, height: 1170)
        await store.enableVirtualDisplay(aspect: .viewport, viewport: viewport)
        let enableReq = try #require(store.displayFocusState.pendingRequestID)
        let virtualInfo = try makeDisplayInfo(id: 77, isVirtual: true, aspect: .viewport, width: 2532, height: 1170)
        try await enqueueSurfaceAndKeyframe(on: fixture.transport, info: virtualInfo, revision: 2, requestID: enableReq)
        try await waitForClientCondition {
            store.isVirtualDisplayActive && store.activeDisplayID == 77 && store.readyInputSurfaceRevision == 2
        }

        await store.setVirtualDisplayAspect(.retina16by10)
        let modeReq = try #require(store.displayFocusState.pendingRequestID)
        try await fixture.transport.enqueueInbound(TestVideoEncoderHelper.makeDisplaySurfaceWireFrame(
            info: virtualInfo, surfaceRevision: 3, requestID: modeReq, rejection: .modeApplyRejected
        ))
        try await fixture.transport.enqueueInbound(TestVideoEncoderHelper.makeVideoWireFrame(
            surfaceRevision: 3, sequence: 2, isKeyframe: true
        ))
        try await waitForClientCondition {
            store.displayFocusState.pendingRequestID == nil
                && store.displayFocusState.activeVirtualDisplayAspect == .viewport
                && store.displayFocusState.surfaceNoticeBanner != nil
        }

        await store.setVirtualDisplayAspect(.retina16by10)
        let retinaReq = try #require(store.displayFocusState.pendingRequestID)
        let retinaInfo = try makeDisplayInfo(id: 77, isVirtual: true, aspect: .retina16by10, width: 3840, height: 2400)
        try await enqueueSurfaceAndKeyframe(on: fixture.transport, info: retinaInfo, revision: 4, requestID: retinaReq)
        try await waitForClientCondition {
            store.activeDisplayID == 77 && store.displayFocusState.activeVirtualDisplayAspect == .retina16by10
        }

        await store.disableVirtualDisplay()
        let disableReq = try #require(store.displayFocusState.pendingRequestID)
        let physicalInfo = try makeDisplayInfo(id: 1, width: 320, height: 180)
        try await enqueueSurfaceAndKeyframe(
            on: fixture.transport, info: physicalInfo, revision: 5, requestID: disableReq
        )
        try await waitForClientCondition {
            !store.isVirtualDisplayActive && store.displayFocusState.desiredVirtualDisplayRequest == nil
        }
    }

    @Test("Dual-WSS reordering gates input until authoritative and video match [control:vd-client-dualwss-reordering]")
    func dualWSSReorderingBlocksInputUntilAuthoritativeAndPresentedMatch() async throws {
        let fixture = try await makeDisplayFocusClientFixture()
        let store = fixture.store
        defer { Task { await store.disconnect(reason: "test end") } }

        let info2 = try makeDisplayInfo(id: 2, width: 640, height: 360)
        try await fixture.transport.enqueueInbound(TestVideoEncoderHelper.makeDisplaySurfaceWireFrame(
            info: info2, surfaceRevision: 2
        ))
        try await waitForClientCondition { store.displayFocusState.activeOutcome?.surfaceRevision == 2 }
        #expect(store.readyInputSurfaceRevision == nil)

        try await fixture.transport.enqueueInbound(TestVideoEncoderHelper.makeVideoWireFrame(
            surfaceRevision: 1, sequence: 1, isKeyframe: true
        ))
        try await fixture.transport.enqueueInbound(TestVideoEncoderHelper.makeVideoWireFrame(
            surfaceRevision: 2, sequence: 2, isKeyframe: false
        ))
        try await waitUntilEarlierFramesHandled(on: fixture.transport, pingTimestamp: 901)
        await store.dispatchInputEvents([.pointerMove(normalizedX: 0.5, normalizedY: 0.5)])
        #expect(await fixture.transport.sentSurfaceInputs.isEmpty)

        try await fixture.transport.enqueueInbound(TestVideoEncoderHelper.makeVideoWireFrame(
            surfaceRevision: 2, sequence: 3, isKeyframe: true
        ))
        try await waitForClientCondition { store.readyInputSurfaceRevision == 2 }
        await store.dispatchInputEvents([.pointerMove(normalizedX: 0.4, normalizedY: 0.6)])
        try await waitForClientCondition { await fixture.transport.sentSurfaceInputs.last?.surfaceRevision == 2 }

        try await fixture.transport.enqueueInbound(TestVideoEncoderHelper.makeVideoWireFrame(
            surfaceRevision: 3, sequence: 4, isKeyframe: true
        ))
        try await waitForClientCondition { store.videoRenderer.presentedSurfaceRevision == 3 }
        #expect(store.readyInputSurfaceRevision == nil)
        await store.dispatchInputEvents([.pointerMove(normalizedX: 0.2, normalizedY: 0.2)])
        #expect(await fixture.transport.sentSurfaceInputs.count == 1)

        try await fixture.transport.enqueueInbound(TestVideoEncoderHelper.makeDisplaySurfaceWireFrame(
            info: info2, surfaceRevision: 3
        ))
        try await waitForClientCondition { store.readyInputSurfaceRevision == 3 }
        await store.dispatchInputEvents([.pointerMove(normalizedX: 0.7, normalizedY: 0.7)])
        try await waitForClientCondition { await fixture.transport.sentSurfaceInputs.last?.surfaceRevision == 3 }

        let unavailable = try ControlMessage.surfaceChanged(SurfaceOutcome.unavailable(.noDisplays)).encode()
        try await fixture.transport.enqueueInbound(WireFrame(channel: .control, payload: unavailable))
        try await waitForClientCondition {
            store.unavailableSurfaceReason == .noDisplays && store.videoRenderer.presentedSurfaceRevision == nil
        }
    }

    @Test("Focus Window refreshes catalog, pauses sheet focus, and notices close [control:vd-client-focus-window]")
    func focusWindowCatalogModalPauseAndFallbackNotice() async throws {
        let fixture = try await makeDisplayFocusClientFixture()
        let store = fixture.store
        defer { Task { await store.disconnect(reason: "test end") } }

        store.displayFocusState.isDisplayFocusSheetPresented = true
        #expect(store.isWorkspaceFocused == false)
        store.displayFocusState.isDisplayFocusSheetPresented = false
        #expect(store.isWorkspaceFocused)

        await store.refreshWindowCatalog()
        let listReq = try #require(store.displayFocusState.pendingWindowListRequestID)
        let identity = try WindowIdentity(windowID: 501, ownerPID: 99, catalogRevision: 4)
        let descriptor = try WindowDescriptor(
            identity: identity,
            title: "Editor",
            applicationName: "Xcode",
            bundleID: "com.apple.dt.Xcode",
            availability: .visible
        )
        let listPayload = try ControlMessage.windowList(
            requestID: listReq, catalogRevision: 4, windows: [descriptor]
        ).encode()
        try await fixture.transport.enqueueInbound(WireFrame(channel: .control, payload: listPayload))
        try await waitForClientCondition {
            store.displayFocusState.availableWindows.count == 1 && store.displayFocusState.windowCatalogRevision == 4
        }

        await store.focusWindow(identity)
        let focusReq = try #require(store.displayFocusState.pendingRequestID)
        let windowInfo = try WindowSurfaceInfo(
            identity: identity, title: "Editor", applicationName: "Xcode", width: 1200, height: 800, scaleFactor: 2
        )
        let focusOutcome = try SurfaceOutcome(requestID: focusReq, surfaceRevision: 2, surface: .window(windowInfo))
        try await fixture.transport.enqueueInbound(WireFrame(
            channel: .control, payload: ControlMessage.surfaceChanged(focusOutcome).encode()
        ))
        try await fixture.transport.enqueueInbound(TestVideoEncoderHelper.makeVideoWireFrame(
            surfaceRevision: 2, sequence: 1, isKeyframe: true
        ))
        try await waitForClientCondition {
            store.focusedWindowInfo?.identity == identity && store.readyInputSurfaceRevision == 2
        }

        let fallbackInfo = try makeDisplayInfo(id: 1, width: 320, height: 180)
        try await fixture.transport.enqueueInbound(TestVideoEncoderHelper.makeDisplaySurfaceWireFrame(
            info: fallbackInfo, surfaceRevision: 3, requestID: nil
        ))
        try await waitForClientCondition {
            store.focusedWindowInfo == nil
                && store.displayFocusState.surfaceNoticeBanner == "Focused window ended. Switched back to display."
        }
    }

    @Test("Late superseded responses, superseded syncs, and revision regressions do not overwrite state")
    func lateSupersededRepliesAndRevisionRegressionsAreRejected() async throws {
        let fixture = try await makeDisplayFocusClientFixture()
        let store = fixture.store
        defer { Task { await store.disconnect(reason: "test end") } }

        await store.selectDisplay(2)
        let reqA = try #require(store.displayFocusState.pendingRequestID)
        await store.selectDisplay(3)
        let reqB = try #require(store.displayFocusState.pendingRequestID)

        let info3 = try makeDisplayInfo(id: 3, width: 640, height: 360)
        try await enqueueSurfaceAndKeyframe(on: fixture.transport, info: info3, revision: 3, requestID: reqB)
        try await waitForClientCondition {
            store.activeDisplayID == 3 && store.displayFocusState.pendingRequestID == nil
        }

        let info2 = try makeDisplayInfo(id: 2, width: 640, height: 360)
        try await fixture.transport.enqueueInbound(TestVideoEncoderHelper.makeDisplaySurfaceWireFrame(
            info: info2, surfaceRevision: 2, requestID: reqA
        ))
        try await fixture.transport.enqueueInbound(TestVideoEncoderHelper.makeDisplaySurfaceWireFrame(
            info: info2, surfaceRevision: 2, requestID: nil
        ))
        try await waitUntilEarlierFramesHandled(on: fixture.transport, pingTimestamp: 902)
        #expect(store.activeDisplayID == 3)
        #expect(store.displayFocusState.activeOutcome?.surfaceRevision == 3)

        await store.requestSurfaceSync()
        let syncID = try #require(store.displayFocusState.pendingRequestID)
        await store.selectDisplay(2)
        let reqC = try #require(store.displayFocusState.pendingRequestID)
        #expect(reqC != syncID)

        try await fixture.transport.enqueueInbound(TestVideoEncoderHelper.makeDisplaySurfaceWireFrame(
            info: info3, surfaceRevision: 3, requestID: syncID
        ))
        try await waitUntilEarlierFramesHandled(on: fixture.transport, pingTimestamp: 903)
        #expect(store.displayFocusState.pendingRequestID == reqC)
    }

    @Test("Stalled control write hits request deadline and closes transport for recovery")
    func stalledControlWriteTimesOutAndClosesTransportForRecovery() async throws {
        let fixture = try await makeDisplayFocusClientFixture(surfaceRequestTimeout: .milliseconds(80))
        let store = fixture.store

        await fixture.transport.armStallNextControlWrite()
        let switchTask = Task { @MainActor in
            await store.selectDisplay(2)
        }
        try await waitForClientCondition { await fixture.transport.closed }
        let closedOnTimeout = await fixture.transport.closed
        let pendingCleared = store.displayFocusState.pendingRequestID == nil
        await fixture.transport.close()
        await switchTask.value
        await store.disconnect(reason: "test end")

        #expect(closedOnTimeout)
        #expect(pendingCleared)
    }

    @Test("Attached AVSampleBufferDisplaySink observes ReadyForDisplayDidChange notification")
    func attachedDisplaySinkAdvancesRevisionOnReadyForDisplayNotification() async throws {
        let sink = AVSampleBufferDisplaySink()
        var callbackCount = 0
        sink.onReadyForDisplayChanged = { _ in
            callbackCount += 1
        }
        NotificationCenter.default.post(
            name: .AVSampleBufferDisplayLayerReadyForDisplayDidChange,
            object: sink.displayLayer
        )
        try await waitForClientCondition(label: "ReadyForDisplayDidChange observer callback") {
            callbackCount == 1
        }
        #expect(callbackCount == 1)

        let renderer = HardwareVideoRenderer(sink: sink)
        let payloads = try TestVideoEncoderHelper.cachedH264KeyframeAndDeltaPayloads()
        let rev2Key = try makeH264Packet(rev: 2, seq: 0, ts: 1_000_000, keyframe: true, payload: payloads.keyframe)
        try await TestWindowLease.withWindow(frame: CGRect(x: 0, y: 0, width: 320, height: 180)) { window in
            let host = UIHostingController(
                rootView: VideoDisplaySurfaceView(renderer: renderer, cursorState: PredictedCursorState())
            )
            host.safeAreaRegions = []
            window.rootViewController = host
            window.makeKeyAndVisible()
            window.layoutIfNeeded()
            try await waitForClientCondition(
                timeout: .seconds(10),
                label: "displayLayer superlayer attachment"
            ) {
                sink.displayLayer.superlayer != nil
            }

            renderer.applyAuthoritativeSurfaceRevision(2)
            #expect(renderer.decodeFrame(rev2Key) == .rendered(sequence: 0, isKeyframe: true))
            try await waitForClientCondition(
                timeout: .seconds(10),
                label: "presentedSurfaceRevision == 2"
            ) {
                renderer.presentedSurfaceRevision == 2
            }
        }
    }

    @Test("Held key release behind a stalled write still triggers surface request timeout and teardown")
    func heldInputReleaseBehindStalledWriteStillTriggersTimeout() async throws {
        let fixture = try await makeDisplayFocusClientFixture(surfaceRequestTimeout: .milliseconds(80))
        let store = fixture.store
        let keyframe = try TestVideoEncoderHelper.makeVideoWireFrame(surfaceRevision: 1, sequence: 1, isKeyframe: true)
        await fixture.transport.enqueueInbound(keyframe)
        try await waitForClientCondition { store.readyInputSurfaceRevision == 1 }

        await store.enqueuePhysicalKeyDown(hidUsageCode: 4, modifiers: [])?.value
        try await waitForClientCondition { await !fixture.transport.sentSurfaceInputs.isEmpty }

        await fixture.transport.armStallNextWrite()
        let switchTask = Task { @MainActor in
            await store.selectDisplay(2)
        }
        try await waitForClientCondition { await fixture.transport.closed }
        let closedOnTimeout = await fixture.transport.closed
        let pendingCleared = store.displayFocusState.pendingRequestID == nil
        await fixture.transport.close()
        await switchTask.value
        await store.disconnect(reason: "test end")

        #expect(closedOnTimeout)
        #expect(pendingCleared)
    }
}

extension ClientDisplayAndFocusTests {
    @Test("Early recovery keyframe before unavailable outcome does not poison recovery revision floor")
    func earlyRecoveryKeyframeDoesNotPoisonUnavailableRevisionFloor() throws {
        let payloads = try TestVideoEncoderHelper.cachedH264KeyframeAndDeltaPayloads()
        let sink = SpyVideoDisplaySink()
        let renderer = HardwareVideoRenderer(sink: sink)

        renderer.applyAuthoritativeSurfaceRevision(1)
        let rev1Key = try makeH264Packet(rev: 1, seq: 0, ts: 1_000_000, keyframe: true, payload: payloads.keyframe)
        #expect(renderer.decodeFrame(rev1Key) == .rendered(sequence: 0, isKeyframe: true))
        #expect(renderer.presentedSurfaceRevision == 1)

        let earlyRev2Key = try makeH264Packet(rev: 2, seq: 0, ts: 1_016_667, keyframe: true, payload: payloads.keyframe)
        #expect(renderer.decodeFrame(earlyRev2Key) == .rendered(sequence: 0, isKeyframe: true))
        sink.markReadyForDisplay()
        #expect(renderer.presentedSurfaceRevision == 2)

        renderer.applyAuthoritativeSurfaceRevision(0)
        #expect(renderer.presentedSurfaceRevision == nil)

        let staleRev1Delta = try makeH264Packet(
            rev: 1,
            seq: 1,
            ts: 1_020_000,
            keyframe: false,
            payload: payloads.delta
        )
        #expect(renderer.decodeFrame(staleRev1Delta) == .droppedAwaitingKeyframe)

        let requestsBeforeRecovery = renderer.keyframeRequestCount
        renderer.applyAuthoritativeSurfaceRevision(2)
        #expect(renderer.keyframeRequestCount == requestsBeforeRecovery + 1)

        let recoveredRev2Key = try makeH264Packet(
            rev: 2,
            seq: 2,
            ts: 1_033_333,
            keyframe: true,
            payload: payloads.keyframe
        )
        #expect(renderer.decodeFrame(recoveredRev2Key) == .rendered(sequence: 2, isKeyframe: true))
        sink.markReadyForDisplay()
        #expect(renderer.presentedSurfaceRevision == 2)
    }

    @Test("Queued keyframe while surface is authoritatively unavailable cannot repaint cleared layer")
    func queuedKeyframeWhileUnavailableStaysDroppedUntilPositiveControl() throws {
        let payloads = try TestVideoEncoderHelper.cachedH264KeyframeAndDeltaPayloads()
        let sink = SpyVideoDisplaySink()
        let renderer = HardwareVideoRenderer(sink: sink)

        renderer.applyAuthoritativeSurfaceRevision(1)
        let rev1Key = try makeH264Packet(rev: 1, seq: 0, ts: 1_000_000, keyframe: true, payload: payloads.keyframe)
        #expect(renderer.decodeFrame(rev1Key) == .rendered(sequence: 0, isKeyframe: true))
        #expect(renderer.presentedSurfaceRevision == 1)

        renderer.applyAuthoritativeSurfaceRevision(0)
        let requestsBeforeUnavailableFailure = renderer.keyframeRequestCount
        renderer.handleDisplayLayerFailure()
        #expect(renderer.keyframeRequestCount == requestsBeforeUnavailableFailure)

        let enqueuedBeforeDelayed = sink.enqueuedBuffers.count
        let delayedRev2Key = try makeH264Packet(
            rev: 2,
            seq: 0,
            ts: 1_016_667,
            keyframe: true,
            payload: payloads.keyframe
        )
        #expect(renderer.decodeFrame(delayedRev2Key) == .droppedAwaitingKeyframe)
        #expect(sink.enqueuedBuffers.count == enqueuedBeforeDelayed)
        #expect(renderer.presentedSurfaceRevision == nil)

        let requestsBeforeRecovery = renderer.keyframeRequestCount
        renderer.applyAuthoritativeSurfaceRevision(2)
        #expect(renderer.keyframeRequestCount == requestsBeforeRecovery + 1)

        let recoveredRev2Key = try makeH264Packet(
            rev: 2,
            seq: 1,
            ts: 1_033_333,
            keyframe: true,
            payload: payloads.keyframe
        )
        #expect(renderer.decodeFrame(recoveredRev2Key) == .rendered(sequence: 1, isKeyframe: true))
        sink.markReadyForDisplay()
        #expect(renderer.presentedSurfaceRevision == 2)
    }

    @Test("Display failure during outage still requests keyframe after repeated revision zero")
    func displayFailureDuringOutageSurvivesRepeatedRevisionZero() {
        let renderer = HardwareVideoRenderer(sink: SpyVideoDisplaySink())
        renderer.applyAuthoritativeSurfaceRevision(1)
        renderer.applyAuthoritativeSurfaceRevision(0)
        renderer.handleDisplayLayerFailure()
        #expect(renderer.keyframeRequestCount == 0)

        renderer.applyAuthoritativeSurfaceRevision(0)
        renderer.applyAuthoritativeSurfaceRevision(2)
        #expect(renderer.keyframeRequestCount == 1)
    }
}

private func makeH264Packet(
    rev: UInt64,
    seq: UInt64,
    ts: UInt64,
    keyframe: Bool,
    payload: Data
) throws -> VideoFramePacket {
    try VideoFramePacket(
        surfaceRevision: rev,
        sequence: seq,
        timestampUs: ts,
        codec: .h264,
        isKeyframe: keyframe,
        width: 320,
        height: 180,
        payload: payload
    )
}

@MainActor
private func verifyWriteFailureAndTimeoutResync(
    store: WorkspaceStore,
    transport: ScriptedDisplayFocusTransport,
    info: DisplaySurfaceInfo
) async throws {
    await transport.setFailNextControlWrites(1)
    await store.selectDisplay(2)
    try await waitForClientCondition {
        await transport.sentControlMessages.contains {
            if case .requestSurfaceSync = $0 {
                return true
            }
            return false
        }
    }
    let syncReqID = try #require(store.displayFocusState.pendingRequestID)
    try await transport.enqueueInbound(TestVideoEncoderHelper.makeDisplaySurfaceWireFrame(
        info: info, surfaceRevision: 3, requestID: syncReqID
    ))
    try await waitForClientCondition { store.displayFocusState.pendingRequestID == nil }

    await store.selectDisplay(2)
    try await waitForClientCondition {
        let syncCount = await transport.sentControlMessages.filter {
            if case .requestSurfaceSync = $0 {
                return true
            }
            return false
        }.count
        return syncCount >= 2
    }
    try await waitForClientCondition { store.displayFocusState.pendingRequestID == nil }
}
