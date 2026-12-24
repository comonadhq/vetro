import CapturePipeline
import CoreProtocol
import CoreVideo
import Foundation
import VirtualDisplayRuntime
@testable import VetroHost

actor HostSurfaceCaptureDouble: DisplayCaptureSource, WindowCaptureSource, DisplayListDouble {
    var displays: [DisplayDescriptor]
    var windows: [AdvertisedWindowEntry]
    var listFailure: CaptureError?
    typealias WindowFrameHandler = @Sendable (CapturedPixelBuffer, UInt64, CapturedWindowFrameGeometry?) -> Void
    private var activeWindowStreamID: UUID?
    private var windowFrameHandlers: [UUID: WindowFrameHandler] = [:]
    private var windowInactiveHandlers: [UUID: @Sendable () -> Void] = [:]
    private var onStopHook: (@Sendable () async -> Void)?

    init(displays: [DisplayDescriptor], windows: [AdvertisedWindowEntry] = []) {
        self.displays = displays
        self.windows = windows
    }

    func setDisplays(_ next: [DisplayDescriptor]) {
        displays = next
    }

    func setWindows(_ next: [AdvertisedWindowEntry]) {
        windows = next
    }

    func setListFailure(_ error: CaptureError?) {
        listFailure = error
    }

    func setOnStopHook(_ hook: (@Sendable () async -> Void)?) {
        onStopHook = hook
    }

    func listDisplays() async throws(CaptureError) -> [DisplayDescriptor] {
        if let listFailure {
            throw listFailure
        }
        return displays
    }

    func startCapture(
        streamID _: UUID,
        displayID: UInt32,
        configuration _: VideoEncoderConfiguration,
        onFrame _: @escaping @Sendable (CapturedPixelBuffer, UInt64) -> Void
    ) async throws(CaptureError) {
        if let listFailure {
            throw listFailure
        }
        guard displays.contains(where: { $0.id == displayID }) else { throw .displayNotFound(displayID) }
    }

    func stopCapture(streamID _: UUID?) async {
        if let hook = onStopHook {
            onStopHook = nil
            await hook()
        }
    }

    func listWindows(catalogRevision: UInt64) async throws(CaptureError) -> [AdvertisedWindowEntry] {
        if let listFailure {
            throw listFailure
        }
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
        configuration _: VideoEncoderConfiguration,
        onFrame: @escaping @Sendable (CapturedPixelBuffer, UInt64, CapturedWindowFrameGeometry?) -> Void,
        onInactive: @escaping @Sendable () -> Void
    ) async throws(CaptureError) {
        guard windows.contains(where: {
            $0.descriptor.identity.windowID == identity.windowID
                && $0.descriptor.identity.ownerPID == identity.ownerPID
        }) else {
            throw .windowNotFound(identity.windowID)
        }
        activeWindowStreamID = streamID
        windowFrameHandlers[streamID] = onFrame
        windowInactiveHandlers[streamID] = onInactive
    }

    func emitActiveWindowFrame(geometry: CapturedWindowFrameGeometry, timestampUs: UInt64 = 1000) throws {
        guard let id = activeWindowStreamID, let handler = windowFrameHandlers[id] else { return }
        var pixelBuffer: CVPixelBuffer?
        let status = CVPixelBufferCreate(
            kCFAllocatorDefault,
            64,
            64,
            kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange,
            nil,
            &pixelBuffer
        )
        guard status == kCVReturnSuccess, let buffer = pixelBuffer else {
            throw CaptureError.streamFailed("double pixel buffer failed")
        }
        handler(CapturedPixelBuffer(buffer), timestampUs, geometry)
    }

    func triggerActiveWindowInactive() {
        guard let id = activeWindowStreamID else { return }
        windowInactiveHandlers[id]?()
    }
}

actor StubVirtualDisplayProvider: VirtualDisplayProviding {
    private let captureDouble: any DisplayListDouble
    var activeOwner: UUID?
    var activeID: UInt32?
    var activeAspect: DisplayAspect?
    var activeMode: RetinaDisplayMode?
    var failNextApply = false
    var unavailable = false
    var releaseCount = 0
    var releaseAllCount = 0
    private var beforeConfigureHook: (@Sendable () async -> Void)?
    private var beforeReleaseHook: (@Sendable () -> Void)?
    private var pauseNextConfigure = false
    private var configureEntered = false
    private var configureEnteredContinuation: CheckedContinuation<Void, Never>?
    private var configureResumeContinuation: CheckedContinuation<Void, Never>?

    init(captureDouble: any DisplayListDouble) {
        self.captureDouble = captureDouble
    }

    func setBeforeConfigureHook(_ hook: (@Sendable () async -> Void)?) {
        beforeConfigureHook = hook
    }

    func setBeforeReleaseHook(_ hook: @escaping @Sendable () -> Void) {
        beforeReleaseHook = hook
    }

    func armConfigurePause() {
        pauseNextConfigure = true
        configureEntered = false
    }

    func waitForConfigureEntry() async {
        if configureEntered {
            configureEntered = false
            return
        }
        await withCheckedContinuation { continuation in
            configureEnteredContinuation = continuation
        }
    }

    func resumePausedConfigure() {
        configureResumeContinuation?.resume()
        configureResumeContinuation = nil
    }

    func setFailNextApply(_ value: Bool) {
        failNextApply = value
    }

    func setUnavailable(_ value: Bool) {
        unavailable = value
    }

    func configure(ownerID: UUID, request: VirtualDisplayRequest) async -> VirtualDisplayResolution {
        await configure(ownerID: ownerID, request: request, isAuthorized: { true })
    }

    func configure(
        ownerID: UUID,
        request: VirtualDisplayRequest,
        isAuthorized: @escaping @Sendable () -> Bool
    ) async -> VirtualDisplayResolution {
        if let beforeConfigureHook {
            await beforeConfigureHook()
        }
        if pauseNextConfigure {
            pauseNextConfigure = false
            if let waiter = configureEnteredContinuation {
                configureEnteredContinuation = nil
                waiter.resume()
            } else {
                configureEntered = true
            }
            await withCheckedContinuation { continuation in
                configureResumeContinuation = continuation
            }
        }
        guard isAuthorized() else {
            return .physicalDisplayRequired(.ownerInvalidated)
        }
        if unavailable {
            return .physicalDisplayRequired(.unavailable)
        }
        let mode = RetinaDisplayMode.resolve(request)
        if activeOwner == ownerID, let existingID = activeID, let existingMode = activeMode {
            if failNextApply {
                failNextApply = false
                return .unchanged(id: existingID, mode: existingMode, rejection: .applyRejected)
            }
            activeMode = mode
            activeAspect = request.aspect
            await addOrUpdateVirtualDisplay(id: existingID, mode: mode)
            return .virtualDisplay(id: existingID, mode: mode)
        }
        let id: UInt32 = 777
        activeOwner = ownerID
        activeID = id
        activeMode = mode
        activeAspect = request.aspect
        await addOrUpdateVirtualDisplay(id: id, mode: mode)
        return .virtualDisplay(id: id, mode: mode)
    }

    func invalidateOwner(_: UUID) async {}

    func release(ownerID: UUID) async -> DisplayReleaseReceipt {
        if activeOwner == ownerID {
            beforeReleaseHook?()
            releaseCount += 1
            activeOwner = nil
            activeID = nil
            activeMode = nil
            activeAspect = nil
            await removeVirtualDisplay(id: 777)
        }
        return .removed
    }

    func releaseAll() async -> DisplayReleaseReceipt {
        releaseAllCount += 1
        activeOwner = nil
        activeID = nil
        activeMode = nil
        activeAspect = nil
        await removeVirtualDisplay(id: 777)
        return .removed
    }

    func activeVirtualDisplayID(for ownerID: UUID) async -> UInt32? {
        activeOwner == ownerID ? activeID : nil
    }

    func activeVirtualDisplayAspect(for ownerID: UUID) async -> DisplayAspect? {
        activeOwner == ownerID ? activeAspect : nil
    }

    private func addOrUpdateVirtualDisplay(id: UInt32, mode: RetinaDisplayMode) async {
        var current = await captureDouble.displays.filter { $0.id != id }
        current.append(DisplayDescriptor(
            id: id,
            name: "Vetro Display",
            width: UInt16(clamping: mode.pointWidth),
            height: UInt16(clamping: mode.pointHeight),
            scaleFactor: 2
        ))
        await captureDouble.setDisplays(current)
    }

    private func removeVirtualDisplay(id: UInt32) async {
        let filtered = await captureDouble.displays.filter { $0.id != id }
        await captureDouble.setDisplays(filtered)
    }
}

final class InMemoryHostSerialStore: VirtualDisplaySerialStoring, @unchecked Sendable {
    private var next: UInt32 = 1

    func reserveNextSerial() throws(VirtualDisplaySerialError) -> UInt32 {
        defer { next &+= 1 }
        return next
    }
}

actor StuckCreateVirtualDisplayDriver: VirtualDisplayDriver {
    private var entered = false
    private var enteredContinuation: CheckedContinuation<Void, Never>?
    private var resumeContinuation: CheckedContinuation<Void, Never>?
    private var releasedLeaseIDs: Set<UUID> = []

    func isAvailable() async -> Bool {
        true
    }

    func createDisplay(name _: String, mode _: RetinaDisplayMode, serial _: UInt32) async -> VirtualDisplayHandleInfo? {
        entered = true
        enteredContinuation?.resume()
        enteredContinuation = nil
        await withCheckedContinuation { continuation in
            resumeContinuation = continuation
        }
        return VirtualDisplayHandleInfo(leaseID: UUID(), displayID: 991)
    }

    func applyMode(leaseID _: UUID, mode _: RetinaDisplayMode) async -> Bool {
        true
    }

    func releaseDisplay(leaseID: UUID) async {
        releasedLeaseIDs.insert(leaseID)
    }

    func isDisplayOnline(_: UInt32) async -> Bool {
        false
    }

    func waitForCreateEntry() async {
        if entered {
            return
        }
        await withCheckedContinuation { continuation in
            enteredContinuation = continuation
        }
    }

    func resumeCreate() {
        resumeContinuation?.resume()
        resumeContinuation = nil
    }

    func releasedCount() -> Int {
        releasedLeaseIDs.count
    }
}

actor PollingVirtualDisplayDriver: VirtualDisplayDriver {
    private let captureDouble: HostSurfaceCaptureDouble
    private var nextDisplayID: UInt32 = 900
    private(set) var createCount = 0
    private var onlineDisplays: Set<UInt32> = []
    private var leaseDisplays: [UUID: UInt32] = [:]
    private var pauseNextPoll = false
    private var pollEntered = false
    private var pollEnteredContinuation: CheckedContinuation<Void, Never>?
    private var pollResumeContinuation: CheckedContinuation<Void, Never>?

    init(captureDouble: HostSurfaceCaptureDouble) {
        self.captureDouble = captureDouble
    }

    func armPollPause() {
        pauseNextPoll = true
        pollEntered = false
    }

    func waitForPollEntry() async {
        if pollEntered {
            pollEntered = false
            return
        }
        await withCheckedContinuation { continuation in
            pollEnteredContinuation = continuation
        }
    }

    func resumePoll() {
        pollResumeContinuation?.resume()
        pollResumeContinuation = nil
    }

    func isAvailable() async -> Bool {
        true
    }

    func createDisplay(name _: String, mode: RetinaDisplayMode, serial _: UInt32) async -> VirtualDisplayHandleInfo? {
        createCount += 1
        nextDisplayID += 1
        let leaseID = UUID()
        let id = nextDisplayID
        leaseDisplays[leaseID] = id
        onlineDisplays.insert(id)
        var displays = await captureDouble.displays.filter { $0.id != id }
        displays.append(DisplayDescriptor(
            id: id,
            name: "Vetro Display",
            width: UInt16(clamping: mode.pointWidth),
            height: UInt16(clamping: mode.pointHeight),
            scaleFactor: 2
        ))
        await captureDouble.setDisplays(displays)
        return VirtualDisplayHandleInfo(leaseID: leaseID, displayID: id)
    }

    func applyMode(leaseID: UUID, mode _: RetinaDisplayMode) async -> Bool {
        leaseDisplays[leaseID] != nil
    }

    func releaseDisplay(leaseID: UUID) async {
        if let displayID = leaseDisplays.removeValue(forKey: leaseID), !pauseNextPoll {
            onlineDisplays.remove(displayID)
        }
    }

    func isDisplayOnline(_ displayID: UInt32) async -> Bool {
        if pauseNextPoll {
            pauseNextPoll = false
            if let waiter = pollEnteredContinuation {
                pollEnteredContinuation = nil
                waiter.resume()
            } else {
                pollEntered = true
            }
            await withCheckedContinuation { continuation in
                pollResumeContinuation = continuation
            }
            onlineDisplays.remove(displayID)
        }
        return onlineDisplays.contains(displayID)
    }
}
