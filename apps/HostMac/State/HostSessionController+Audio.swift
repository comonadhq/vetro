import AccessibilityReader
import CapturePipeline
import Commander
import CoreProtocol
import Foundation
import InputEngine
import NetworkAdapters

struct HostProductivityServices {
    let pasteboard: (any HostPasteboardAccessing)?
    let clipboardPollInterval: Duration
    let clipboardClock: any Clock<Duration>
    let convertPicture: ClipboardPictureConversion
    let frontmostAppObserver: (any FrontmostApplicationObserving)?
    let gestureShortcutReader: (any SymbolicHotKeyReading)?
    let accessibilityPort: (any AccessibilityPort)?
    let textFocusPort: (any TextFocusPort)?
    let scrollPlacePort: (any ScrollPlacePort)?
    let windows: HostWindowServices
    let pointPort: (any PointElementPort)?
    let simulator: any SimulatorFinding
    let microphone: HostMicrophoneDevice?

    init(
        pasteboard: (any HostPasteboardAccessing)? = nil,
        clipboardPollInterval: Duration = .milliseconds(350),
        clipboardClock: any Clock<Duration> = ContinuousClock(),
        convertPicture: @escaping ClipboardPictureConversion = ClipboardPicture.convert,
        frontmostAppObserver: (any FrontmostApplicationObserving)? = nil,
        gestureShortcutReader: (any SymbolicHotKeyReading)? = nil,
        accessibilityPort: (any AccessibilityPort)? = nil,
        textFocusPort: (any TextFocusPort)? = nil,
        scrollPlacePort: (any ScrollPlacePort)? = nil,
        windows: HostWindowServices = HostWindowServices(),
        pointPort: (any PointElementPort)? = nil,
        simulator: any SimulatorFinding = SystemSimulatorFinder(),
        microphone: HostMicrophoneDevice? = nil
    ) {
        self.pasteboard = pasteboard
        self.clipboardPollInterval = clipboardPollInterval
        self.clipboardClock = clipboardClock
        self.convertPicture = convertPicture
        self.frontmostAppObserver = frontmostAppObserver
        self.gestureShortcutReader = gestureShortcutReader
        self.accessibilityPort = accessibilityPort
        self.textFocusPort = textFocusPort
        self.scrollPlacePort = scrollPlacePort
        self.windows = windows
        self.pointPort = pointPort
        self.simulator = simulator
        self.microphone = microphone
    }

    func scrollPlaces(readsThisMac: Bool) -> ScrollPlaces? {
        (scrollPlacePort ?? (readsThisMac ? SystemPointPort() : nil)).map { port in
            let reader = ScrollPlaceReader(port: port)
            return ScrollPlaces { await reader.isMap(at: CGPoint(x: $0.x, y: $0.y)) }
        }
    }

    func screenReaders(_ windows: (any LiveWindowGeometryChecking)?, readsThisMac: Bool) -> HostScreenReaders {
        HostScreenReaders(
            windows: windows,
            scrollPlaces: scrollPlaces(readsThisMac: readsThisMac),
            simulator: simulator
        )
    }
}

struct HostScreenReaders {
    let windows: (any LiveWindowGeometryChecking)?
    let scrollPlaces: ScrollPlaces?
    let simulator: any SimulatorFinding
}

extension InputEngine {
    init(
        injector: any HIDEventInjector,
        permissionChecker: any AccessibilityPermissionChecking,
        sessionSecurityChecker: any InputSessionSecurityChecking,
        readers: HostScreenReaders,
        enableNativeMagnifyEvents: Bool
    ) {
        self.init(
            injector: injector,
            permissionChecker: permissionChecker,
            sessionSecurityChecker: sessionSecurityChecker,
            liveWindowChecker: readers.windows,
            enableNativeMagnifyEvents: enableNativeMagnifyEvents,
            scrollPlaces: readers.scrollPlaces,
            simulator: readers.simulator
        )
    }
}

struct PendingBulkDispatch {
    let frame: BulkFrame
    let sessionID: UUID
    let host: HostSessionArbiter
}

struct HostProductivityState {
    let convertPicture: ClipboardPictureConversion
    let pointKindReader: PointKindReader
    var audioRequested = false
    var clientActivity: ClientActivity = .background
    var audioForegroundLeaseActive = false
    var audioStreamState: AudioStreamState = .silent(.notRequested)
    var audioSessionID: UUID?
    var audioPolicyEpoch: UInt64 = 0
    var audioLeaseEpoch: UInt64 = 0
    var audioLeaseTask: Task<Void, Never>?
    var audioPipeline: SystemAudioPipeline?
    var fileReceiver: HostFileReceiver?
    var clipboardImages: HostClipboardImages?
    var clipboardHandoffGeneration: UInt64 = 0
    let clipboardImageSender = ClipboardImageSender()
    let clipboardImageWork = NewestWork()
    var clipboardDenialSessionID: UUID?
    var fileWriteAuthorityGate: (sessionID: UUID, gate: CommitAuthorityGate)?
    var bulkQueue: [PendingBulkDispatch] = []
    var bulkDispatchTask: Task<Void, Never>?
    var clipboardSyncEnabled = false
    var clipboardSyncGeneration: UInt64 = 0
    var clipboardGenerationReady = false
    var clipboardSessionID: UUID?
    var clipboardNextRevision: UInt64 = 1
    var clipboardEchoGuard = HostClipboardEchoGuard()
    var clipboardPushGate = ClipboardPushGate()
    var clipboardPollEpoch: UInt64 = 0
    var clipboardPollTask: Task<Void, Never>?
    var isClipboardMessageOnItsWay = false
    var frontmostAppSessionID: UUID?
    var lastSentFrontmostBundleID: FrontmostAppBundleID?
    var hasSentFrontmostApp = false
    var lastSentSimulatorState: SimulatorState?
    var microphone = MacMicrophone()
    var microphoneSessionID: UUID?
    var menuSearchTask: Task<Void, Never>?
    let menuSearchWork = NewestWork()
    var wantedMenuSearch: UUID?
    var textFocus = HostTextFocusState()
    struct ClientTouchAnchor: Equatable, Sendable {
        let point: GroundingPoint
        let kind: PointKind
        let sessionID: UUID
        let surfaceRevision: UInt64
        let ownerProcessID: Int32
        let bundleID: String?
        let capturedAt: ContinuousClock.Instant
    }

    let pointKindWork = NewestWork()
    var pointKindTask: Task<Void, Never>?
    var pointQuestionGeneration: UInt64 = 0
    var clientTouchAnchor: ClientTouchAnchor?
    var job: HostFollowedJob?
    let jobAnswerWork = NewestWork()
    let jobStartWork = NewestWork()
    var wantedJobID: UUID?
    var isJobAnswerPressing = false
    var jobLookInterval = Duration.seconds(2)
    var jobSignInterval = Duration.seconds(1)

    init(services: HostProductivityServices) {
        convertPicture = services.convertPicture
        pointKindReader = PointKindReader(port: services.pointPort ?? SystemPointPort())
    }
}

private func sleepAudioLease<C: Clock>(on clock: C, duration: Duration) async throws where C.Duration == Duration {
    try await clock.sleep(for: duration)
}

extension HostSessionController {
    var audioStreamState: AudioStreamState {
        productivity.audioStreamState
    }

    func handleSetAudioEnabled(_ enabled: Bool, sessionID: UUID, on host: HostSessionArbiter) async {
        guard isHosting, activeSessionID == sessionID, activeSessionWelcomeSent else {
            return
        }
        productivity.audioPolicyEpoch &+= 1
        let expectedEpoch = productivity.audioPolicyEpoch
        productivity.audioRequested = enabled
        if !enabled {
            cancelAudioForegroundLease()
            await host.flushAudio(forSession: sessionID)
            guard productivity.audioPolicyEpoch == expectedEpoch, isHosting, activeSessionID == sessionID else {
                return
            }
        }
        await reconcileHostAudio(expectedEpoch: expectedEpoch, sessionID: sessionID, on: host)
    }

    func handleClientActivity(_ activity: ClientActivity, sessionID: UUID, on host: HostSessionArbiter) async {
        guard isHosting, activeSessionID == sessionID, activeSessionWelcomeSent else {
            return
        }
        productivity.audioPolicyEpoch &+= 1
        let expectedEpoch = productivity.audioPolicyEpoch
        productivity.clientActivity = activity
        reconcileHostClipboardSync(sessionID: sessionID, on: host)
        await reconcileFrontmostAppObservation(sessionID: sessionID, on: host)
        await reconcileMicrophone(sessionID: sessionID, on: host)
        guard productivity.audioPolicyEpoch == expectedEpoch, isHosting, activeSessionID == sessionID else {
            return
        }
        if activity == .foreground {
            renewAudioForegroundLease(for: sessionID, on: host)
        } else {
            cancelAudioForegroundLease()
            await host.flushAudio(forSession: sessionID)
            guard productivity.audioPolicyEpoch == expectedEpoch, isHosting, activeSessionID == sessionID else {
                return
            }
        }
        await reconcileHostAudio(expectedEpoch: expectedEpoch, sessionID: sessionID, on: host)
    }

    func reconcileStreamsBesideThePicture(sessionID: UUID, on host: HostSessionArbiter?) async {
        updateMicrophoneBlock()
        guard let host, isHosting, activeSessionID == sessionID, activeSessionWelcomeSent else {
            return
        }
        productivity.audioPolicyEpoch &+= 1
        let expectedEpoch = productivity.audioPolicyEpoch
        reconcileHostClipboardSync(sessionID: sessionID, on: host)
        await reconcileFrontmostAppObservation(sessionID: sessionID, on: host)
        await reconcileHostAudio(expectedEpoch: expectedEpoch, sessionID: sessionID, on: host)
    }

    func stopHostAudio(forSession sessionID: UUID?) async {
        if let sessionID, let owner = productivity.audioSessionID, owner != sessionID {
            return
        }
        productivity.audioPolicyEpoch &+= 1
        cancelAudioForegroundLease()
        productivity.audioRequested = false
        productivity.clientActivity = .background
        productivity.audioSessionID = nil
        productivity.audioStreamState = .silent(.notRequested)
        let pipeline = productivity.audioPipeline
        productivity.audioPipeline = nil
        if let pipeline {
            await pipeline.stop()
        }
        if let sessionID {
            await sessionArbiter?.flushAudio(forSession: sessionID)
        }
    }

    private func reconcileHostAudio(expectedEpoch: UInt64, sessionID: UUID, on host: HostSessionArbiter) async {
        let effectiveActivity: ClientActivity = if productivity.clientActivity == .foreground,
                                                   productivity.audioForegroundLeaseActive {
            .foreground
        } else {
            .background
        }
        let isStoppedOnTheMac = productivity.audioRequested && surfaceState.isCaptureSuppressedByUserStop
        let demand = AudioCaptureDemand(
            requested: productivity.audioRequested && !isStoppedOnTheMac,
            clientActivity: effectiveActivity
        )
        let desired = isStoppedOnTheMac ? .silent(.captureUnavailable) : demand.streamState

        if case .streaming = desired {
            let pipeline = ensureAudioPipeline(for: sessionID, on: host)
            guard let pipeline else {
                await emitAudioStateIfChanged(.silent(.captureUnavailable), sessionID: sessionID, on: host)
                return
            }
            let applied = await pipeline.apply(demand)
            guard productivity.audioPolicyEpoch == expectedEpoch, isHosting, activeSessionID == sessionID else {
                await pipeline.stop()
                return
            }
            await emitAudioStateIfChanged(applied, sessionID: sessionID, on: host)
            return
        }

        if let pipeline = productivity.audioPipeline {
            _ = await pipeline.apply(demand)
        }
        await host.flushAudio(forSession: sessionID)
        guard productivity.audioPolicyEpoch == expectedEpoch, isHosting, activeSessionID == sessionID else {
            return
        }
        await emitAudioStateIfChanged(desired, sessionID: sessionID, on: host)
    }

    private func emitAudioStateIfChanged(
        _ next: AudioStreamState,
        sessionID: UUID,
        on host: HostSessionArbiter
    ) async {
        guard productivity.audioStreamState != next else {
            return
        }
        productivity.audioStreamState = next
        await sendControl(.audioState(next), sessionID: sessionID, on: host)
    }

    private func ensureAudioPipeline(for sessionID: UUID, on host: HostSessionArbiter) -> SystemAudioPipeline? {
        if let existing = productivity.audioPipeline, productivity.audioSessionID == sessionID {
            return existing
        }
        guard let encoder = try? audioEncoderFactory() else {
            return nil
        }
        let pipeline = SystemAudioPipeline(source: audioSource, encoder: encoder) { packet in
            guard let payload = try? packet.encode(),
                  let frame = try? WireFrame(channel: .audio, payload: payload)
            else {
                return
            }
            try? await host.sendFrame(frame, forSession: sessionID)
        }
        productivity.audioPipeline = pipeline
        productivity.audioSessionID = sessionID
        return pipeline
    }

    private func renewAudioForegroundLease(for sessionID: UUID, on host: HostSessionArbiter) {
        cancelAudioForegroundLease()
        productivity.audioForegroundLeaseActive = true
        productivity.audioLeaseEpoch &+= 1
        let expectedLeaseEpoch = productivity.audioLeaseEpoch
        let leaseClock = audioLeaseClock
        let leaseDuration = audioForegroundLeaseDuration
        productivity.audioLeaseTask = Task { @MainActor [weak self] in
            do {
                try await sleepAudioLease(on: leaseClock, duration: leaseDuration)
            } catch {
                return
            }
            guard let self,
                  !Task.isCancelled,
                  self.productivity.audioLeaseEpoch == expectedLeaseEpoch,
                  self.isHosting,
                  self.activeSessionID == sessionID
            else {
                return
            }
            self.productivity.audioForegroundLeaseActive = false
            self.productivity.audioPolicyEpoch &+= 1
            let expectedEpoch = self.productivity.audioPolicyEpoch
            await host.flushAudio(forSession: sessionID)
            guard self.productivity.audioPolicyEpoch == expectedEpoch,
                  self.isHosting,
                  self.activeSessionID == sessionID
            else {
                return
            }
            await self.reconcileHostAudio(expectedEpoch: expectedEpoch, sessionID: sessionID, on: host)
        }
    }

    private func cancelAudioForegroundLease() {
        productivity.audioForegroundLeaseActive = false
        productivity.audioLeaseEpoch &+= 1
        productivity.audioLeaseTask?.cancel()
        productivity.audioLeaseTask = nil
    }
}
