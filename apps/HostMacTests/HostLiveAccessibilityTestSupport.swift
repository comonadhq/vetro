import CapturePipeline
import CoreProtocol
import CryptoNoise
import Foundation
import InputEngine
import NetworkAdapters
import Synchronization
import Testing
import VirtualDisplayRuntime
@testable import VetroHost

@MainActor
final class RecordingHostPasteboard: HostPasteboardAccessing {
    private(set) var changeCount = 1
    private var storedText: String?
    private(set) var writeCount = 0

    var isReadable: Bool { true }
    var itemTypes: [[String]] { storedText == nil ? [] : [[ClipboardTypes.text]] }

    func read(_ type: String) async -> Data? {
        type == ClipboardTypes.text ? storedText.map { Data($0.utf8) } : nil
    }

    func writeItem(_: [ClipboardRepresentation]) -> Int? { nil }

    func writeString(_ text: String) -> Int? {
        writeCount += 1
        storedText = text
        changeCount += 1
        return changeCount
    }
}

@MainActor
final class FakeAccessibilityPermissionObserver: AccessibilityPermissionObserving {
    private(set) var startCount = 0
    private(set) var stopCount = 0
    private(set) var isObserving = false
    private(set) var lastCallback: (@MainActor () -> Void)?
    private var onChange: (@MainActor () -> Void)?

    func startObserving(onChange: @escaping @MainActor () -> Void) {
        startCount += 1
        isObserving = true
        self.onChange = onChange
        lastCallback = onChange
    }

    func stopObserving() {
        stopCount += 1
        isObserving = false
        onChange = nil
    }

    func postChange() {
        onChange?()
    }
}

struct LiveAccessibilityRig {
    let hostKey: NoisePrivateKey
    let accessChecker: StubAccessibilityChecker
    let accessObserver: FakeAccessibilityPermissionObserver
    let powerPort: StubHostPowerControlPort
    let pasteboard: RecordingHostPasteboard
    let virtualDisplay: StubVirtualDisplayProvider
    let downloadsDir: URL
    let careFixture: TempCleanupHomeFixture
    let controller: HostSessionController
    let client: ClientQuicTransport

    @MainActor
    static func makeConnected() async throws -> Self {
        let display = DisplayDescriptor(id: 1, name: "Built-in", width: 1920, height: 1080, scaleFactor: 2)
        let captureDouble = HostSurfaceCaptureDouble(displays: [display])
        let virtualDisplay = StubVirtualDisplayProvider(captureDouble: captureDouble)
        let accessChecker = StubAccessibilityChecker(trusted: true)
        let accessObserver = FakeAccessibilityPermissionObserver()
        let powerPort = StubHostPowerControlPort(lockSucceeds: true, canSleep: true, sleepSucceeds: true)
        let pasteboard = RecordingHostPasteboard()
        let downloadsDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("vetro-live-tcc-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: downloadsDir, withIntermediateDirectories: true)
        let careFixture = try HostCleanupTestSupport.makeTempHomeFixture()
        let auditLog = InMemoryCareAuditLog(protectedDirectoryPath: careFixture.auditDir.path)
        let hostKey = NoisePrivateKey()
        let controller = try HostSessionController(
            hostStaticKey: hostKey,
            hostName: "Studio Mac",
            enableBonjour: false,
            peerStore: InMemoryPeerStore(),
            captureSource: captureDouble,
            downloadsStaging: LocalDownloadsStaging(downloadsDirectory: downloadsDir, availableBytes: { _ in nil }),
            encoderFactory: instantEncoder,
            inputInjector: StubHIDInjector(),
            accessibilityChecker: accessChecker,
            accessibilityObserver: accessObserver,
            screenRecordingChecker: StubScreenRecordingChecker(granted: true),
            displayBoundsResolver: { _ in .defaultBounds },
            virtualDisplayManager: virtualDisplay,
            tailnetSettings: makeIsolatedHostTailnetSettings(),
            productivityServices: HostProductivityServices(pasteboard: pasteboard),
            powerServices: HostPowerServices(
                assertionPort: RecordingPowerAssertionPort(),
                powerControlPort: powerPort,
                lockPollInterval: .milliseconds(1),
                lockPollAttempts: 3
            ),
            careServices: HostCareServices(
                homeDirectoryPath: careFixture.homeDir.path,
                allowedApplicationRoots: [careFixture.homeDir.appendingPathComponent("Applications").path],
                filePort: CareFiles(trashDirectoryOverride: careFixture.homeDir.appendingPathComponent(".Trash")),
                runningAppsPort: StubRunningApplicationsPort(),
                auditLog: auditLog,
                cleanupSystem: FakeCleanupSystem(homeDirectoryPath: careFixture.homeDir.path)
            )
        )
        let client = try await connectClient(on: controller, hostKey: hostKey)
        return Self(
            hostKey: hostKey,
            accessChecker: accessChecker,
            accessObserver: accessObserver,
            powerPort: powerPort,
            pasteboard: pasteboard,
            virtualDisplay: virtualDisplay,
            downloadsDir: downloadsDir,
            careFixture: careFixture,
            controller: controller,
            client: client
        )
    }

    @MainActor
    private static func connectClient(
        on controller: HostSessionController,
        hostKey: NoisePrivateKey
    ) async throws -> ClientQuicTransport {
        try await controller.startHosting(port: 0)
        let port = try #require(controller.listeningPort)
        let offer = try await controller.beginPairing(mode: .qrCode, advertisedHost: "127.0.0.1")
        let client = ClientQuicTransport()
        _ = try await client.pair(
            host: "127.0.0.1",
            port: port,
            hostPublicKey: hostKey.publicKey,
            preSharedKey: offer.ticket.preSharedKey,
            clientName: "Alex iPhone"
        )
        let welcomeInputEnabled = try await sendHelloAndAwaitWelcome(
            on: client,
            deviceName: "Alex iPhone",
            supportsHEVC: true
        )
        #expect(welcomeInputEnabled)
        try await showFirstPicture(on: controller)
        return client
    }

    @MainActor
    func tearDown() async {
        await client.close()
        await controller.stopHosting()
        try? FileManager.default.removeItem(at: downloadsDir)
        careFixture.cleanup()
    }
}

actor GatedDownloadsStaging: DownloadsStaging {
    private let inner: LocalDownloadsStaging
    private var pauseCommit = false
    private var commitEntered = false
    private var commitEnteredWaiter: CheckedContinuation<Void, Never>?
    private var commitResumeWaiter: CheckedContinuation<Void, Never>?
    private var commitEndWaiter: CheckedContinuation<Void, Never>?

    init(downloadsDirectory: URL) {
        inner = LocalDownloadsStaging(downloadsDirectory: downloadsDirectory, availableBytes: { _ in nil })
    }

    func armCommitPause() {
        pauseCommit = true
        commitEntered = false
    }

    func waitForCommitEntry() async {
        if commitEntered {
            commitEntered = false
            return
        }
        await withCheckedContinuation { continuation in
            commitEnteredWaiter = continuation
        }
    }

    func finishCommit() async {
        await withCheckedContinuation { continuation in
            commitEndWaiter = continuation
            commitResumeWaiter?.resume()
            commitResumeWaiter = nil
        }
    }

    func openStaging(for offer: FileOffer, sessionID: UUID) async throws(DownloadsStagingError) -> URL {
        try await inner.openStaging(for: offer, sessionID: sessionID)
    }

    func append(_ bytes: Data, to staging: URL) async throws(DownloadsStagingError) {
        try await inner.append(bytes, to: staging)
    }

    func commitExclusive(
        attemptToken: UUID,
        staging: URL,
        name: TransferBasename,
        authorityGate: CommitAuthorityGate
    ) async -> DownloadsCommitResult {
        defer {
            commitEndWaiter?.resume()
            commitEndWaiter = nil
        }
        if pauseCommit {
            pauseCommit = false
            if let waiter = commitEnteredWaiter {
                commitEnteredWaiter = nil
                waiter.resume()
            } else {
                commitEntered = true
            }
            await withCheckedContinuation { continuation in
                commitResumeWaiter = continuation
            }
        }
        return await inner.commitExclusive(
            attemptToken: attemptToken,
            staging: staging,
            name: name,
            authorityGate: authorityGate
        )
    }

    func discard(staging: URL) async {
        await inner.discard(staging: staging)
    }
}

actor GatedVirtualDisplayDriver: VirtualDisplayDriver {
    private let captureDouble: HostSurfaceCaptureDouble
    private(set) var createCalls = 0
    private(set) var applyCalls = 0
    private(set) var releaseCalls = 0
    private var nextID: UInt32 = 880
    private var leases: [UUID: UInt32] = [:]
    private var online: Set<UInt32> = []
    private var onIsAvailable: (@Sendable () -> Void)?
    private var onCreateDisplay: (@Sendable () -> Void)?
    private var onBeforeReleaseAuthorized: (@Sendable () -> Void)?

    init(captureDouble: HostSurfaceCaptureDouble) {
        self.captureDouble = captureDouble
    }

    func setHooks(
        onIsAvailable: (@Sendable () -> Void)? = nil,
        onCreateDisplay: (@Sendable () -> Void)? = nil,
        onBeforeReleaseAuthorized: (@Sendable () -> Void)? = nil
    ) {
        self.onIsAvailable = onIsAvailable
        self.onCreateDisplay = onCreateDisplay
        self.onBeforeReleaseAuthorized = onBeforeReleaseAuthorized
    }

    func isAvailable() async -> Bool {
        if let hook = onIsAvailable {
            onIsAvailable = nil
            hook()
        }
        return true
    }

    func createDisplay(name _: String, mode: RetinaDisplayMode, serial _: UInt32) async -> VirtualDisplayHandleInfo? {
        createCalls += 1
        nextID += 1
        let leaseID = UUID()
        let displayID = nextID
        leases[leaseID] = displayID
        online.insert(displayID)
        var displays = await captureDouble.displays.filter { $0.id != displayID }
        displays.append(DisplayDescriptor(
            id: displayID,
            name: "Vetro Display",
            width: UInt16(clamping: mode.pointWidth),
            height: UInt16(clamping: mode.pointHeight),
            scaleFactor: 2
        ))
        await captureDouble.setDisplays(displays)
        if let hook = onCreateDisplay {
            onCreateDisplay = nil
            hook()
        }
        return VirtualDisplayHandleInfo(leaseID: leaseID, displayID: displayID)
    }

    func applyMode(leaseID: UUID, mode _: RetinaDisplayMode) async -> Bool {
        applyCalls += 1
        return leases[leaseID] != nil
    }

    func releaseDisplay(leaseID: UUID) async {
        releaseCalls += 1
        if let displayID = leases.removeValue(forKey: leaseID) {
            online.remove(displayID)
            let filtered = await captureDouble.displays.filter { $0.id != displayID }
            await captureDouble.setDisplays(filtered)
        }
    }

    func releaseDisplay(leaseID: UUID, isAuthorized: @escaping @Sendable () -> Bool) async -> Bool {
        if let hook = onBeforeReleaseAuthorized {
            onBeforeReleaseAuthorized = nil
            hook()
        }
        guard isAuthorized() else {
            return false
        }
        await releaseDisplay(leaseID: leaseID)
        return true
    }

    func createDisplay(
        name: String,
        mode: RetinaDisplayMode,
        serial: UInt32,
        isAuthorized: @escaping @Sendable () -> Bool
    ) async -> VirtualDisplayHandleInfo? {
        guard isAuthorized() else {
            return nil
        }
        return await createDisplay(name: name, mode: mode, serial: serial)
    }

    func applyMode(
        leaseID: UUID,
        mode: RetinaDisplayMode,
        isAuthorized: @escaping @Sendable () -> Bool
    ) async -> Bool {
        guard isAuthorized() else {
            return false
        }
        return await applyMode(leaseID: leaseID, mode: mode)
    }

    func isDisplayOnline(_ displayID: UInt32) async -> Bool {
        online.contains(displayID)
    }
}

final class ScriptedAccessibilityChecker: AccessibilityPermissionChecking, @unchecked Sendable {
    private struct State {
        var trusted: Bool
        var revokeAfterRemainingTrueChecks: Int?
        var checks = 0
    }

    private let state: Mutex<State>

    init(trusted: Bool) {
        state = Mutex(State(trusted: trusted, revokeAfterRemainingTrueChecks: nil))
    }

    func setTrusted(_ value: Bool) {
        state.withLock {
            $0.trusted = value
            $0.revokeAfterRemainingTrueChecks = nil
        }
    }

    func revokeAfterTrueChecks(_ count: Int) {
        state.withLock {
            $0.trusted = true
            $0.revokeAfterRemainingTrueChecks = count
        }
    }

    func checkCount() -> Int {
        state.withLock { $0.checks }
    }

    func isAccessibilityTrusted() -> Bool {
        state.withLock { current in
            current.checks += 1
            guard current.trusted else {
                return false
            }
            if let remaining = current.revokeAfterRemainingTrueChecks {
                if remaining <= 0 {
                    current.trusted = false
                    current.revokeAfterRemainingTrueChecks = nil
                    return false
                }
                current.revokeAfterRemainingTrueChecks = remaining - 1
            }
            return true
        }
    }

    func requestAccessibilityPrompt() -> Bool {
        isAccessibilityTrusted()
    }
}

final class GateSignal: @unchecked Sendable {
    private struct State {
        var entered = false
        var released = false
        var enteredWaiter: CheckedContinuation<Void, Never>?
        var releaseWaiter: CheckedContinuation<Void, Never>?
    }

    private let state = Mutex(State())

    func signalEnteredAndWait() async {
        let enteredWaiter = state.withLock { current -> CheckedContinuation<Void, Never>? in
            current.entered = true
            let pending = current.enteredWaiter
            current.enteredWaiter = nil
            return pending
        }
        enteredWaiter?.resume()
        await withCheckedContinuation { continuation in
            let alreadyReleased = state.withLock { current -> Bool in
                if !current.released {
                    current.releaseWaiter = continuation
                }
                return current.released
            }
            if alreadyReleased {
                continuation.resume()
            }
        }
    }

    func waitUntilEntered() async {
        await withCheckedContinuation { continuation in
            let alreadyEntered = state.withLock { current -> Bool in
                if !current.entered {
                    current.enteredWaiter = continuation
                }
                return current.entered
            }
            if alreadyEntered {
                continuation.resume()
            }
        }
    }

    func release() {
        let waiter = state.withLock { current -> CheckedContinuation<Void, Never>? in
            current.released = true
            let pending = current.releaseWaiter
            current.releaseWaiter = nil
            return pending
        }
        waiter?.resume()
    }
}
