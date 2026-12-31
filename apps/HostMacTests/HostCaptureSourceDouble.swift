import CapturePipeline
import CoreProtocol
import Foundation
import InputEngine
import Synchronization

protocol DisplayListDouble: Actor {
    var displays: [DisplayDescriptor] { get }
    func setDisplays(_ next: [DisplayDescriptor])
}

final class DisplayBoundsBox: Sendable {
    private let current = Mutex(DisplayBounds.defaultBounds)

    var value: DisplayBounds {
        current.withLock { $0 }
    }

    func set(_ bounds: DisplayBounds) {
        current.withLock { $0 = bounds }
    }
}

actor CountingDisplayCaptureSource: DisplayCaptureSource, WindowCaptureSource, DisplayListDouble {
    nonisolated let displayBounds = DisplayBoundsBox()
    private let heldStartGate = UnlockAsyncTestGate()
    private var heldStartError: CaptureError?
    private let heldListGate = UnlockAsyncTestGate()
    private let heldWindowListGate = UnlockAsyncTestGate()
    private(set) var displays: [DisplayDescriptor]
    private(set) var startsWithCursor: [Bool] = []
    private(set) var updatesOfCursor: [Bool] = []
    private(set) var hiddenAtStarts: [Int32?] = []
    private(set) var hiddenAtUpdates: [Int32?] = []
    private var isHelperMissing = false
    private let heldUpdateGate = UnlockAsyncTestGate()
    private var isRefusingNextUpdate = false
    private var windows: [AdvertisedWindowEntry]
    private var starts = 0
    private var failingStarts = 0
    private var windowStarts = 0
    private var stopCalls = 0
    private var activeDisplayInactive: (@Sendable (DisplayStreamInactiveReason) -> Void)?
    private var activeWindowInactive: (@Sendable (DisplayStreamInactiveReason) -> Void)?
    private var shouldUserStopNextWindowStart = false
    private var sendDisplayFrame: (@Sendable (CapturedPixelBuffer, UInt64) -> Void)?
    private var sendWindowFrame: (@Sendable (CapturedPixelBuffer, UInt64, CapturedWindowFrameGeometry?) -> Void)?
    private var blockedUserStopDisplayID: UInt32?
    private var windowStartThrowAfterRelease: CaptureError?
    private var displayStartGate = UnlockAsyncTestGate()
    private var windowStartGate = UnlockAsyncTestGate()
    private var stopGate = UnlockAsyncTestGate()

    init(displays: [DisplayDescriptor], windows: [AdvertisedWindowEntry] = []) {
        self.displays = displays
        self.windows = windows
    }

    func blockNextStopCapture() async { await stopGate.arm() }
    func awaitStopCaptureEntered() async { await stopGate.awaitEntered() }
    func releaseBlockedStopCapture() async { await stopGate.release() }
    func blockDisplayStartWithUserStop(displayID: UInt32) async {
        blockedUserStopDisplayID = displayID
        await displayStartGate.arm()
    }

    func awaitDisplayStartEntered() async { await displayStartGate.awaitEntered() }
    func releaseBlockedDisplayStart() async { await displayStartGate.release() }
    func startCallCount() -> Int { starts }
    func failNextStarts(_ count: Int) { failingStarts = count }

    func holdNextStart(throwing error: CaptureError? = nil) async {
        heldStartError = error
        await heldStartGate.arm()
    }

    func awaitHeldStart() async { await heldStartGate.awaitEntered() }
    func releaseHeldStart() async { await heldStartGate.release() }
    func holdNextWindowList() async { await heldWindowListGate.arm() }
    func awaitHeldWindowList() async { await heldWindowListGate.awaitEntered() }
    func releaseHeldWindowList() async { await heldWindowListGate.release() }
    func holdNextUpdate() async { await heldUpdateGate.arm() }
    func awaitHeldUpdate() async { await heldUpdateGate.awaitEntered() }
    func releaseHeldUpdate() async { await heldUpdateGate.release() }
    func refuseNextUpdate() { isRefusingNextUpdate = true }
    func loseTheHelper() { isHelperMissing = true }
    func holdNextList() async { await heldListGate.arm() }
    func awaitHeldList() async { await heldListGate.awaitEntered() }
    func releaseHeldList() async { await heldListGate.release() }
    func windowStartCallCount() -> Int { windowStarts }
    func stopCallCount() -> Int { stopCalls }
    func setDisplays(_ next: [DisplayDescriptor]) { displays = next }
    func setWindows(_ next: [AdvertisedWindowEntry]) { windows = next }
    func fireUserStopDuringNextWindowStart() { shouldUserStopNextWindowStart = true }
    func blockNextWindowStart(throwing error: CaptureError? = nil) async {
        windowStartThrowAfterRelease = error
        await windowStartGate.arm()
    }

    func awaitWindowStartEntered() async { await windowStartGate.awaitEntered() }
    func releaseBlockedWindowStart() async { await windowStartGate.release() }

    func simulateDisplayInactive(reason: DisplayStreamInactiveReason = .systemInactive) {
        let callback = activeDisplayInactive
        activeDisplayInactive = nil
        callback?(reason)
    }

    func emitDisplayFrame(timestampUs: UInt64) throws {
        try sendDisplayFrame?(makeTestPixelBuffer(width: 64, height: 64), timestampUs)
    }

    func emitWindowFrame(in frame: CGRect) throws {
        let (width, height) = (Double(frame.width), Double(frame.height))
        let content = try SurfaceRect(x: 0, y: 0, width: width, height: height)
        try sendWindowFrame?(makeTestPixelBuffer(width: 64, height: 64), 1000, CapturedWindowFrameGeometry(
            windowFrameGlobalPoints: SurfaceRect(x: frame.minX, y: frame.minY, width: width, height: height),
            contentInWindowPoints: content,
            contentInVideoPixels: content,
            videoSize: ViewportPixels(width: UInt32(width), height: UInt32(height))
        ))
    }

    func simulateWindowInactive(reason: DisplayStreamInactiveReason = .systemInactive) {
        let callback = activeWindowInactive
        activeWindowInactive = nil
        callback?(reason)
    }

    func listDisplays() async throws(CaptureError) -> [DisplayDescriptor] {
        await heldListGate.pauseIfArmed()
        return displays
    }

    func startCapture(
        streamID: UUID,
        displayID: UInt32,
        configuration: VideoEncoderConfiguration,
        onFrame: @escaping @Sendable (CapturedPixelBuffer, UInt64) -> Void
    ) async throws(CaptureError) {
        try await startCapture(
            streamID: streamID,
            displayID: displayID,
            configuration: configuration,
            onFrame: onFrame,
            onInactive: { _ in }
        )
    }

    func startCapture(
        streamID _: UUID,
        displayID: UInt32,
        configuration: VideoEncoderConfiguration,
        onFrame: @escaping @Sendable (CapturedPixelBuffer, UInt64) -> Void,
        onInactive: @escaping @Sendable (DisplayStreamInactiveReason) -> Void
    ) async throws(CaptureError) {
        guard displays.contains(where: { $0.id == displayID }) else { throw .displayNotFound(displayID) }
        if blockedUserStopDisplayID == displayID {
            blockedUserStopDisplayID = nil
            await displayStartGate.pauseIfArmed()
            throw .userStopped
        }
        if failingStarts > 0 {
            failingStarts -= 1
            throw .streamFailed("scripted failure")
        }
        if isHelperMissing, let processID = configuration.hiddenProcessID {
            throw .hiddenProcessNotListed(processID)
        }
        await heldStartGate.pauseIfArmed()
        if let error = heldStartError {
            heldStartError = nil
            throw error
        }
        sendDisplayFrame = onFrame
        activeDisplayInactive = onInactive
        hiddenAtStarts.append(configuration.hiddenProcessID)
        starts += 1
        startsWithCursor.append(configuration.showsCursor)
    }

    func updateCapture(streamID _: UUID, configuration: VideoEncoderConfiguration) async throws(CaptureError) {
        guard !isRefusingNextUpdate else {
            isRefusingNextUpdate = false
            throw .streamFailed("refused")
        }
        updatesOfCursor.append(configuration.showsCursor)
        hiddenAtUpdates.append(configuration.hiddenProcessID)
        await heldUpdateGate.pauseIfArmed()
    }

    func listWindows(catalogRevision: UInt64) async throws(CaptureError) -> [AdvertisedWindowEntry] {
        await heldWindowListGate.pauseIfArmed()
        return windows.compactMap { entry in
            guard let id = try? WindowIdentity(
                      windowID: entry.descriptor.identity.windowID,
                      ownerPID: entry.descriptor.identity.ownerPID,
                      catalogRevision: catalogRevision
                  ),
                  let desc = try? WindowDescriptor(
                      identity: id,
                      title: entry.descriptor.title,
                      applicationName: entry.descriptor.applicationName,
                      bundleID: entry.descriptor.bundleID,
                      availability: entry.descriptor.availability
                  )
            else { return nil }
            return AdvertisedWindowEntry(
                descriptor: desc,
                windowFrameGlobalPoints: entry.windowFrameGlobalPoints,
                scaleFactor: entry.scaleFactor
            )
        }
    }

    func startWindowCapture(
        streamID: UUID,
        identity: WindowIdentity,
        configuration: VideoEncoderConfiguration,
        onFrame: @escaping @Sendable (CapturedPixelBuffer, UInt64, CapturedWindowFrameGeometry?) -> Void,
        onInactive: @escaping @Sendable () -> Void
    ) async throws(CaptureError) {
        try await startWindowCapture(
            streamID: streamID,
            identity: identity,
            configuration: configuration,
            onFrame: onFrame,
            onInactiveWithReason: { _ in onInactive() }
        )
    }

    func startWindowCapture(
        streamID _: UUID,
        identity: WindowIdentity,
        configuration: VideoEncoderConfiguration,
        onFrame: @escaping @Sendable (CapturedPixelBuffer, UInt64, CapturedWindowFrameGeometry?) -> Void,
        onInactiveWithReason: @escaping @Sendable (DisplayStreamInactiveReason) -> Void
    ) async throws(CaptureError) {
        guard windows.contains(where: {
            $0.descriptor.identity.windowID == identity.windowID
                && $0.descriptor.identity.ownerPID == identity.ownerPID
        }) else {
            throw .windowNotFound(identity.windowID)
        }
        activeWindowInactive = onInactiveWithReason
        sendWindowFrame = onFrame
        windowStarts += 1
        startsWithCursor.append(configuration.showsCursor)
        if shouldUserStopNextWindowStart {
            shouldUserStopNextWindowStart = false
            onInactiveWithReason(.userStopped)
            try? await Task.sleep(for: .milliseconds(15))
        }
        await windowStartGate.pauseIfArmed()
        if let thrown = windowStartThrowAfterRelease {
            windowStartThrowAfterRelease = nil
            throw thrown
        }
    }

    func stopCapture(streamID _: UUID?) async {
        stopCalls += 1
        await stopGate.pauseIfArmed()
    }
}

actor UnlockAsyncTestGate {
    private var armed = false
    private var entered = false
    private var enteredContinuation: CheckedContinuation<Void, Never>?
    private var releaseContinuation: CheckedContinuation<Void, Never>?

    func arm() { (armed, entered) = (true, false) }
    func awaitEntered() async { if !entered { await withCheckedContinuation { enteredContinuation = $0 } } }

    func pauseIfArmed() async {
        guard armed else { return }
        armed = false
        entered = true
        let wait = enteredContinuation
        enteredContinuation = nil
        wait?.resume()
        await withCheckedContinuation { releaseContinuation = $0 }
    }

    func release() {
        let wait = releaseContinuation
        releaseContinuation = nil
        wait?.resume()
    }
}
