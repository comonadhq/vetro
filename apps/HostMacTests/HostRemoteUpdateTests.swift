import CapturePipeline
import CoreProtocol
import CryptoNoise
import Foundation
import InputEngine
import NetworkAdapters
import Sparkle
import Synchronization
import Testing
@testable import VetroHost

private final class BlockingRelaunchAuditLog: CareAuditLogging {
    let protectedDirectoryPath = "/var/empty/vetro-audit-blocking"
    private let delegate = InMemoryCareAuditLog()
    private let enteredRelaunch = DispatchSemaphore(value: 0)
    private let releaseRelaunch = DispatchSemaphore(value: 0)
    private let shouldBlockRelaunch = Mutex(true)

    func waitForRelaunchAuditStart() async {
        await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                self.enteredRelaunch.wait()
                continuation.resume()
            }
        }
    }

    func unblockRelaunchAudit() {
        shouldBlockRelaunch.withLock { $0 = false }
        releaseRelaunch.signal()
    }

    func reserveForConfirm(_ attempt: CareAuditAttempt) -> CareAuditReservationToken? {
        delegate.reserveForConfirm(attempt)
    }

    @discardableResult
    func completeConfirm(_ attempt: CareAuditAttempt, reservation: CareAuditReservationToken) -> Bool {
        delegate.completeConfirm(attempt, reservation: reservation)
    }

    @discardableResult
    func record(_ attempt: CareAuditAttempt) -> Bool {
        if attempt.action == .hostUpdateRelaunch, shouldBlockRelaunch.withLock({ $0 }) {
            enteredRelaunch.signal()
            releaseRelaunch.wait()
        }
        return delegate.record(attempt)
    }
}

@MainActor
final class ScriptedRemoteUpdateDriver: HostRemoteUpdateDriving {
    var currentVersion: HostReleaseVersion
    var availability: HostUpdateAvailability
    var entitlementMode: EntitlementMode
    var isBusyWithLocalUpdate: Bool
    var onRemoteEvent: (@MainActor (HostRemoteUpdateEvent) -> Void)?
    var onBeforeRelaunch: (@MainActor (HostUpdateVersionInfo) async -> Bool)?

    private(set) var startCheckCalls = 0
    private(set) var installedTargets: [HostUpdateVersionInfo] = []
    private(set) var cancelCalls = 0
    private(set) var didInvokeFinalRelaunch = false
    var nextCheckRejection: HostUpdateFailureReason?
    var nextInstallRejection: HostUpdateFailureReason?
    var stagedCandidate: HostUpdateVersionInfo?
    var isRemoteActive = false

    init(
        currentVersion: HostReleaseVersion = HostReleaseVersion(marketingVersion: "1.0.0", buildNumber: "10000999"),
        availability: HostUpdateAvailability = .ready(
            feedURL: URL(string: "https://vetro.comonad.co.uk/appcast.xml") ?? URL(fileURLWithPath: "/"),
            publicEDKeyBase64: Data(repeating: 0xAA, count: 32).base64EncodedString()
        ),
        entitlementMode: EntitlementMode = .storeKitManaged,
        isBusyWithLocalUpdate: Bool = false
    ) {
        self.currentVersion = currentVersion
        self.availability = availability
        self.entitlementMode = entitlementMode
        self.isBusyWithLocalUpdate = isBusyWithLocalUpdate
    }

    func startRemoteCheck() -> HostUpdateFailureReason? {
        if let reason = HostUpdatePolicy.unavailabilityReason(
            for: availability,
            entitlementMode: entitlementMode
        ) {
            return reason
        }
        if isBusyWithLocalUpdate || isRemoteActive {
            return .busy
        }
        if let nextCheckRejection {
            return nextCheckRejection
        }
        startCheckCalls += 1
        isRemoteActive = true
        onRemoteEvent?(.checking)
        return nil
    }

    func startRemoteInstall(expected: HostUpdateVersionInfo) -> HostUpdateFailureReason? {
        if let reason = HostUpdatePolicy.unavailabilityReason(
            for: availability,
            entitlementMode: entitlementMode
        ) {
            return reason
        }
        guard isRemoteActive, let stagedCandidate, stagedCandidate == expected else {
            return .versionMismatch
        }
        if let nextInstallRejection {
            isRemoteActive = false
            self.stagedCandidate = nil
            return nextInstallRejection
        }
        installedTargets.append(expected)
        return nil
    }

    func cancelRemoteUpdate() -> Bool {
        let wasActive = isRemoteActive
        cancelCalls += 1
        isRemoteActive = false
        stagedCandidate = nil
        return wasActive
    }

    func emitAvailable(_ info: HostUpdateAvailableInfo) {
        stagedCandidate = info.available
        onRemoteEvent?(.available(info))
    }

    func emitEvent(_ event: HostRemoteUpdateEvent) {
        switch event {
        case .upToDate, .unavailable, .failed:
            isRemoteActive = false
            stagedCandidate = nil
        case .checking, .available, .downloading, .extracting, .readyToInstall, .installing:
            break
        }
        onRemoteEvent?(event)
    }

    func completeExtractionAndRequestRelaunch(for target: HostUpdateVersionInfo) async {
        onRemoteEvent?(.readyToInstall(target))
        onRemoteEvent?(.installing(target))
        let allowed = await onBeforeRelaunch?(target) ?? false
        if allowed {
            didInvokeFinalRelaunch = true
        }
        isRemoteActive = false
        stagedCandidate = nil
    }
}

@MainActor
@Suite("Host Remote Sparkle Update Authority, Driver, and Audit Log", .serialized)
struct HostRemoteUpdateTests {
    @Test(
        "Authorized check, install, audit, and relaunch teardown [control:host-remote-update-flow]"
    )
    func authorizedUpdateFlowInstallsAuditsAndRelaunchesCleanly() async throws {
        let auditLog = InMemoryCareAuditLog()
        let driver = ScriptedRemoteUpdateDriver()
        let (controller, client) = try await makeConnectedUpdateController(driver: driver, auditLog: auditLog)
        defer { Task { await client.close()
            await controller.stopHosting()
        } }

        try await sendControl(.checkHostUpdate, on: client)
        let checking = try await receiveHostUpdateStatus(on: client)
        #expect(try checking.current == HostUpdateVersionInfo(version: "1.0.0", build: "10000999"))
        #expect(checking.state == .checking)

        let target = try HostUpdateVersionInfo(version: "1.0.1", build: "10001000")
        let availableInfo = try HostUpdateAvailableInfo(available: target, releaseNotesSummary: "Signed bug fixes.")
        driver.emitAvailable(availableInfo)
        #expect(try await receiveHostUpdateStatus(on: client).state == .available(availableInfo))

        try await sendControl(.checkHostUpdate, on: client)
        #expect(try await receiveHostUpdateStatus(on: client).state == .available(availableInfo))
        #expect(driver.startCheckCalls == 1)

        try await sendControl(.installHostUpdate(expectedVersion: "1.0.1", expectedBuild: "10001000"), on: client)
        try await waitUntilMain { driver.installedTargets == [target] }

        driver.emitEvent(.downloading(progressPercent: 50))
        #expect(try await receiveHostUpdateStatus(on: client).state == .downloading(progressPercent: 50))
        driver.emitEvent(.extracting(progressPercent: 80))
        #expect(try await receiveHostUpdateStatus(on: client).state == .extracting(progressPercent: 80))

        let relaunchTask = Task { @MainActor in
            await driver.completeExtractionAndRequestRelaunch(for: target)
        }
        let (receivedStates, receivedRevoke) = await collectRelaunchMessages(on: client)
        await relaunchTask.value

        #expect(receivedStates.contains(.readyToInstall(target)))
        #expect(receivedStates.contains(.installing(target)))
        #expect(receivedStates.contains(.relaunching(target)))
        #expect(receivedRevoke == .hostUpdating)
        #expect(driver.didInvokeFinalRelaunch == true)
        try await waitUntilMain { controller.activeSessionID == nil }

        let entries = auditLog.snapshot()
        #expect(entries.contains { $0.action == "host_update_check" && $0.result == "available" })
        #expect(entries.contains { $0.action == "host_update_install" && $0.result == "installing" })
        #expect(entries.contains { $0.action == "host_update_relaunch" && $0.result == "relaunching" })
        let serializedEntries = try String(data: JSONEncoder().encode(entries), encoding: .utf8) ?? ""
        #expect(!serializedEntries.contains("appcast.xml"))
    }

    @Test(
        "Install rejects mismatch, view-only, Accessibility loss, and admin auth [control:host-remote-update-guards]"
    )
    func updateGuardsEnforceVersionMatchAccessibilityAdminAuthAndSelfBuilt() async throws {
        let auditLog = InMemoryCareAuditLog()
        let accessChecker = StubAccessibilityChecker(trusted: true)
        let driver = ScriptedRemoteUpdateDriver()
        let (controller, client) = try await makeConnectedUpdateController(
            driver: driver,
            auditLog: auditLog,
            accessibilityChecker: accessChecker
        )
        defer { Task { await client.close()
            await controller.stopHosting()
        } }

        try await sendControl(.checkHostUpdate, on: client)
        _ = try await receiveHostUpdateStatus(on: client)
        let staged = try HostUpdateVersionInfo(version: "1.0.1", build: "10001000")
        try driver.emitAvailable(HostUpdateAvailableInfo(available: staged, releaseNotesSummary: "Notes"))
        _ = try await receiveHostUpdateStatus(on: client)

        try await sendControl(.installHostUpdate(expectedVersion: "1.0.2", expectedBuild: "10001000"), on: client)
        #expect(try await receiveHostUpdateStatus(on: client).state == .failed(.versionMismatch))
        #expect(driver.installedTargets.isEmpty)

        driver.nextInstallRejection = .requiresAdminAuth
        try await sendControl(.installHostUpdate(expectedVersion: "1.0.1", expectedBuild: "10001000"), on: client)
        #expect(try await receiveHostUpdateStatus(on: client).state == .failed(.requiresAdminAuth))

        driver.nextInstallRejection = nil
        accessChecker.setTrusted(false)
        try await sendControl(.checkHostUpdate, on: client)
        let denied = try await receiveHostUpdateStatusIgnoringInputPolicy(on: client)
        #expect(denied.state == .failed(.viewOnlyDenied))
        #expect(controller.isForcedViewOnly == true)

        let entries = auditLog.snapshot()
        let mismatchEntry = entries.first { $0.action == "host_update_install" && $0.result == "version_mismatch" }
        #expect(mismatchEntry != nil)
        #expect(mismatchEntry?.targetVersion == "1.0.1 (10001000)")
        #expect(entries.contains { $0.action == "host_update_install" && $0.result == "requires_admin_auth" })
        #expect(entries.contains { $0.action == "host_update_check" && $0.result == "view_only_denied" })
    }

    @Test("Live Accessibility loss before relaunch blocks Sparkle relaunch and cancels safely")
    func liveAccessibilityLossBeforeRelaunchBlocksSparkleRelaunch() async throws {
        let auditLog = InMemoryCareAuditLog()
        let accessChecker = StubAccessibilityChecker(trusted: true)
        let driver = ScriptedRemoteUpdateDriver()
        let (controller, client) = try await makeConnectedUpdateController(
            driver: driver,
            auditLog: auditLog,
            accessibilityChecker: accessChecker
        )
        defer { Task { await client.close()
            await controller.stopHosting()
        } }

        try await sendControl(.checkHostUpdate, on: client)
        _ = try await receiveHostUpdateStatus(on: client)
        let staged = try HostUpdateVersionInfo(version: "1.0.1", build: "10001000")
        try driver.emitAvailable(HostUpdateAvailableInfo(available: staged, releaseNotesSummary: "Notes"))
        _ = try await receiveHostUpdateStatus(on: client)

        try await sendControl(.installHostUpdate(expectedVersion: "1.0.1", expectedBuild: "10001000"), on: client)
        try await waitUntilMain { driver.installedTargets == [staged] }

        accessChecker.setTrusted(false)
        await driver.completeExtractionAndRequestRelaunch(for: staged)

        #expect(driver.didInvokeFinalRelaunch == false)
        #expect(controller.isForcedViewOnly == true)
        #expect(auditLog.snapshot().contains { $0.action == "host_update_relaunch" && $0.result == "view_only_denied" })
    }

    @Test("Cancel during relaunch audit write prevents relaunch status and session close")
    func cancelDuringRelaunchAuditWritePreventsRelaunchAndSessionClose() async throws {
        let auditLog = BlockingRelaunchAuditLog()
        let driver = ScriptedRemoteUpdateDriver()
        let (controller, client) = try await makeConnectedUpdateController(driver: driver, auditLog: auditLog)
        defer { Task { await client.close()
            await controller.stopHosting()
        } }

        try await sendControl(.checkHostUpdate, on: client)
        _ = try await receiveHostUpdateStatus(on: client)
        let staged = try HostUpdateVersionInfo(version: "1.0.1", build: "10001000")
        try driver.emitAvailable(HostUpdateAvailableInfo(available: staged, releaseNotesSummary: "Notes"))
        _ = try await receiveHostUpdateStatus(on: client)

        try await sendControl(.installHostUpdate(expectedVersion: "1.0.1", expectedBuild: "10001000"), on: client)
        try await waitUntilMain { driver.installedTargets == [staged] }

        let relaunchTask = Task { @MainActor in
            await driver.completeExtractionAndRequestRelaunch(for: staged)
        }
        await auditLog.waitForRelaunchAuditStart()

        try await sendControl(.cancelHostUpdate, on: client)
        try await waitUntilMain { driver.cancelCalls == 1 }
        auditLog.unblockRelaunchAudit()
        await relaunchTask.value

        #expect(driver.didInvokeFinalRelaunch == false)
        #expect(controller.remoteUpdate.isRelaunchCommitted == false)
        #expect(controller.activeSessionID != nil)
    }

    @Test("Self-built, unconfigured, busy, and cancel states return typed statuses and audit entries")
    func selfBuiltUnconfiguredBusyAndCancelFlows() async throws {
        let auditLog = InMemoryCareAuditLog()
        let selfBuiltDriver = ScriptedRemoteUpdateDriver(
            availability: .unconfigured(.missingPublicKey),
            entitlementMode: .selfBuilt
        )
        let (controller, client) = try await makeConnectedUpdateController(driver: selfBuiltDriver, auditLog: auditLog)
        defer { Task { await client.close()
            await controller.stopHosting()
        } }

        try await sendControl(.checkHostUpdate, on: client)
        #expect(try await receiveHostUpdateStatus(on: client).state == .unavailable(.selfBuilt))

        selfBuiltDriver.entitlementMode = .storeKitManaged
        selfBuiltDriver.availability = .unconfigured(.insecureFeedURL)
        try await sendControl(.checkHostUpdate, on: client)
        #expect(try await receiveHostUpdateStatus(on: client).state == .unavailable(.unconfigured))

        selfBuiltDriver.availability = .ready(
            feedURL: URL(string: "https://vetro.comonad.co.uk/appcast.xml") ?? URL(fileURLWithPath: "/"),
            publicEDKeyBase64: Data(repeating: 0xAA, count: 32).base64EncodedString()
        )
        selfBuiltDriver.isBusyWithLocalUpdate = true
        try await sendControl(.checkHostUpdate, on: client)
        #expect(try await receiveHostUpdateStatus(on: client).state == .failed(.busy))

        selfBuiltDriver.isBusyWithLocalUpdate = false
        try await sendControl(.checkHostUpdate, on: client)
        #expect(try await receiveHostUpdateStatus(on: client).state == .checking)

        try await sendControl(.cancelHostUpdate, on: client)
        #expect(try await receiveHostUpdateStatus(on: client).state == .failed(.cancelled))
        #expect(selfBuiltDriver.cancelCalls == 1)
        #expect(auditLog.snapshot().contains { $0.action == "host_update_cancel" && $0.result == "cancelled" })
    }
}

extension HostRemoteUpdateTests {
    @Test("Sparkle error classifier, release notes sanitizer, and admin-auth bundle checker obey contracts")
    func sparkleErrorClassifierSanitizerAndAdminAuthChecker() {
        let sigError = NSError(domain: SUSparkleErrorDomain, code: Int(SUError.signatureError.rawValue))
        #expect(SparkleErrorClassifier.failureReason(for: sigError) == .signatureInvalid)

        let innerValidation = NSError(domain: SUSparkleErrorDomain, code: Int(SUError.validationError.rawValue))
        let installerBridge = NSError(
            domain: SUSparkleErrorDomain,
            code: 4005,
            userInfo: [NSUnderlyingErrorKey: innerValidation]
        )
        let wrappedValidation = NSError(
            domain: SUSparkleErrorDomain,
            code: Int(SUError.installationError.rawValue),
            userInfo: [NSUnderlyingErrorKey: installerBridge]
        )
        #expect(SparkleErrorClassifier.failureReason(for: wrappedValidation) == .signatureInvalid)

        let wrappedUnarchiveSig = NSError(
            domain: SUSparkleErrorDomain,
            code: Int(SUError.unarchivingError.rawValue),
            userInfo: [NSUnderlyingErrorKey: innerValidation]
        )
        #expect(SparkleErrorClassifier.failureReason(for: wrappedUnarchiveSig) == .signatureInvalid)

        let cocoaWriteDenied = NSError(domain: NSCocoaErrorDomain, code: NSFileWriteNoPermissionError)
        let wrappedWriteDenied = NSError(
            domain: SUSparkleErrorDomain,
            code: Int(SUError.installationError.rawValue),
            userInfo: [NSUnderlyingErrorKey: cocoaWriteDenied]
        )
        #expect(SparkleErrorClassifier.failureReason(for: wrappedWriteDenied) == .requiresAdminAuth)

        let authLater = NSError(
            domain: SUSparkleErrorDomain,
            code: Int(SUError.installationAuthorizeLaterError.rawValue)
        )
        #expect(SparkleErrorClassifier.failureReason(for: authLater) == .requiresAdminAuth)

        let writeNoPerm = NSError(
            domain: SUSparkleErrorDomain,
            code: Int(SUError.installationWriteNoPermissionError.rawValue)
        )
        #expect(SparkleErrorClassifier.failureReason(for: writeNoPerm) == .requiresAdminAuth)

        let cancelErr = NSError(domain: SUSparkleErrorDomain, code: Int(SUError.installationCanceledError.rawValue))
        #expect(SparkleErrorClassifier.failureReason(for: cancelErr) == .cancelled)

        let downloadErr = NSError(domain: SUSparkleErrorDomain, code: Int(SUError.downloadError.rawValue))
        #expect(SparkleErrorClassifier.failureReason(for: downloadErr) == .networkError)

        let urlErr = NSError(domain: NSURLErrorDomain, code: NSURLErrorNotConnectedToInternet)
        #expect(SparkleErrorClassifier.failureReason(for: urlErr) == .networkError)

        let sanitized = HostRemoteUpdateReleaseNotes.sanitize(
            "<h2>Release 1.0.1</h2><p>Fixes &amp; improvements &lt;safe&gt;.</p>"
        )
        #expect(sanitized == "Release 1.0.1 Fixes & improvements <safe>.")

        let longNotes = String(repeating: "é", count: 3000)
        let truncated = HostRemoteUpdateReleaseNotes.sanitize(longNotes)
        #expect(truncated.utf8.count <= HostUpdateWireLimits.maxReleaseNotesBytes)

        let checker = SystemHostUpdateAuthChecker()
        #expect(checker.requiresAdminAuthorization(bundlePath: "/tmp", installationType: "package") == true)
        #expect(checker.requiresAdminAuthorization(
            bundlePath: "/System/Library/CoreServices/Finder.app",
            installationType: "application"
        ) == true)
    }

    @Test("DualModeSparkleUserDriver runs headlessly in remote mode and enforces admin-auth preflight and cancel")
    func dualModeSparkleUserDriverHandlesRemoteCallbacksHeadlessly() async throws {
        struct StubAuthChecker: HostUpdateInstallAuthorizationChecking {
            let needsAdmin: Bool
            func requiresAdminAuthorization(bundlePath _: String, installationType _: String) -> Bool {
                needsAdmin
            }
        }

        var events: [HostRemoteUpdateEvent] = []
        let driver = DualModeSparkleUserDriver(authChecker: StubAuthChecker(needsAdmin: false))
        driver.onRemoteEvent = { events.append($0) }
        driver.onBeforeRelaunch = { _ in true }

        driver.beginRemoteSession()
        driver.showUserInitiatedUpdateCheck(cancellation: {})
        var foundChoice: SPUUserUpdateChoice?
        driver.handleRemoteUpdateFound(
            candidate: SparkleUpdateCandidate(
                displayVersion: "1.0.2",
                buildVersion: "10001002",
                releaseNotesHTML: "<p>Bug fixes</p>",
                installationType: "application",
                isInformationOnly: false
            ),
            reply: { foundChoice = $0 }
        )
        let target = try HostUpdateVersionInfo(version: "1.0.2", build: "10001002")
        let wrongTarget = try HostUpdateVersionInfo(version: "1.0.9", build: "10001009")
        #expect(driver.approveRemoteInstall(expected: wrongTarget) == .versionMismatch)
        #expect(foundChoice == nil)

        #expect(driver.approveRemoteInstall(expected: target) == nil)
        #expect(foundChoice == .install)

        driver.showDownloadInitiated(cancellation: {})
        driver.showDownloadDidReceiveExpectedContentLength(200)
        driver.showDownloadDidReceiveData(ofLength: 100)
        driver.showDownloadDidStartExtractingUpdate()
        driver.showExtractionReceivedProgress(0.75)

        var readyChoice: SPUUserUpdateChoice?
        driver.showReady(toInstallAndRelaunch: { readyChoice = $0 })
        try await waitUntilMain { readyChoice != nil }
        #expect(readyChoice == .install)
        #expect(driver.didStartRelaunchHandoff == true)
        #expect(events.contains(.checking))
        #expect(events.contains(.downloading(progressPercent: 50)))
        #expect(events.contains(.extracting(progressPercent: 75)))
        #expect(events.contains(.readyToInstall(target)))
        #expect(events.contains(.installing(target)))

        let adminDriver = DualModeSparkleUserDriver(authChecker: StubAuthChecker(needsAdmin: true))
        adminDriver.beginRemoteSession()
        var adminFoundChoice: SPUUserUpdateChoice?
        adminDriver.handleRemoteUpdateFound(
            candidate: SparkleUpdateCandidate(
                displayVersion: "1.0.2",
                buildVersion: "10001002",
                releaseNotesHTML: nil,
                installationType: "application",
                isInformationOnly: false
            ),
            reply: { adminFoundChoice = $0 }
        )
        #expect(adminDriver.approveRemoteInstall(expected: target) == .requiresAdminAuth)
        #expect(adminFoundChoice == .dismiss)
        #expect(adminDriver.mode == .remote)
        adminDriver.handleUpdateCycleFinished(error: nil)
        #expect(adminDriver.mode == .local)
    }

    @Test("Cancel during extraction keeps remote mode and replies skip to late ready callback")
    func cancelDuringExtractionKeepsRemoteModeAndSkipsReadyCallback() async throws {
        struct StubAuthChecker: HostUpdateInstallAuthorizationChecking {
            func requiresAdminAuthorization(bundlePath _: String, installationType _: String) -> Bool { false }
        }
        let driver = DualModeSparkleUserDriver(authChecker: StubAuthChecker())
        driver.beginRemoteSession()
        driver.handleRemoteUpdateFound(
            candidate: SparkleUpdateCandidate(
                displayVersion: "1.0.2",
                buildVersion: "10001002",
                releaseNotesHTML: nil,
                installationType: "application",
                isInformationOnly: false
            ),
            reply: { _ in }
        )
        let target = try HostUpdateVersionInfo(version: "1.0.2", build: "10001002")
        #expect(driver.approveRemoteInstall(expected: target) == nil)
        driver.showDownloadInitiated(cancellation: {})
        driver.showDownloadDidStartExtractingUpdate()

        #expect(driver.cancelRemoteSession() == true)
        #expect(driver.mode == .remote)

        var readyChoice: SPUUserUpdateChoice?
        driver.showReady(toInstallAndRelaunch: { readyChoice = $0 })
        #expect(readyChoice == .skip)
        #expect(driver.mode == .remote)

        driver.handleUpdateCycleFinished(error: nil)
        #expect(driver.mode == .local)
    }

    private func makeConnectedUpdateController(
        driver: ScriptedRemoteUpdateDriver,
        auditLog: any CareAuditLogging,
        accessibilityChecker: StubAccessibilityChecker = StubAccessibilityChecker(trusted: true)
    ) async throws -> (HostSessionController, ClientQuicTransport) {
        let hostKey = NoisePrivateKey()
        let clientKey = NoisePrivateKey()
        let peerStore = InMemoryPeerStore(initialPeers: [
            PairedPeer(id: "iphone", name: "Alex iPhone", publicKey: clientKey.publicKey, pairedAtUnixSeconds: 1000)
        ])
        let display = DisplayDescriptor(id: 1, name: "Built-in", width: 640, height: 360, scaleFactor: 2)
        let controller = try HostSessionController(
            hostStaticKey: hostKey,
            hostName: "Studio Mac",
            enableBonjour: false,
            peerStore: peerStore,
            captureSource: StubDisplayCaptureSource(displays: [display]),
            inputInjector: StubHIDInjector(),
            accessibilityChecker: accessibilityChecker,
            screenRecordingChecker: StubScreenRecordingChecker(granted: true),
            displayBoundsResolver: { _ in .defaultBounds },
            tailnetSettings: makeIsolatedHostTailnetSettings(),
            careServices: HostCareServices(auditLog: auditLog),
            remoteUpdateDriver: driver
        )
        try await controller.startHosting(port: 0)
        let port = try #require(controller.listeningPort)
        let client = ClientQuicTransport(clientStaticKey: clientKey)
        _ = try await client.connect(host: "127.0.0.1", port: port, hostPublicKey: hostKey.publicKey)
        _ = try await sendHelloAndAwaitWelcome(on: client, deviceName: "Alex iPhone", supportsHEVC: true)
        try await waitUntilMain { controller.activeSessionWelcomeSent }
        return (controller, client)
    }

    private func sendControl(_ message: ControlMessage, on client: ClientQuicTransport) async throws {
        try await client.sendFrame(WireFrame(channel: .control, payload: message.encode()))
    }

    private func receiveHostUpdateStatus(on client: ClientQuicTransport) async throws -> HostUpdateStatusPayload {
        for _ in 0 ..< 8 {
            let frame = try await client.receiveFrame()
            if frame.channel == .control,
               case let .hostUpdateStatus(payload) = try ControlMessage.decode(frame.payload) {
                return payload
            }
        }
        throw NetworkAdapterError.requestTimedOut
    }

    private func collectRelaunchMessages(
        on client: ClientQuicTransport
    ) async -> ([HostUpdateState], RevokeSessionReason?) {
        var receivedStates: [HostUpdateState] = []
        var receivedRevoke: RevokeSessionReason?
        for _ in 0 ..< 8 {
            do {
                let frame = try await client.receiveFrame()
                guard frame.channel == .control, let message = try? ControlMessage.decode(frame.payload) else {
                    continue
                }
                switch message {
                case let .hostUpdateStatus(payload):
                    receivedStates.append(payload.state)
                case let .revokeSession(reason):
                    receivedRevoke = reason
                default:
                    break
                }
                if receivedRevoke != nil {
                    break
                }
            } catch {
                break
            }
        }
        return (receivedStates, receivedRevoke)
    }

    private func receiveHostUpdateStatusIgnoringInputPolicy(
        on client: ClientQuicTransport
    ) async throws -> HostUpdateStatusPayload {
        for _ in 0 ..< 12 {
            let frame = try await client.receiveFrame()
            if frame.channel == .control,
               case let .hostUpdateStatus(payload) = try ControlMessage.decode(frame.payload) {
                return payload
            }
        }
        throw NetworkAdapterError.requestTimedOut
    }
}
