import CoreProtocol
import Foundation
import Sparkle

struct SparkleUpdateCandidate: Equatable, Sendable {
    let displayVersion: String
    let buildVersion: String
    let releaseNotesHTML: String?
    let installationType: String
    let isInformationOnly: Bool
}

@MainActor
final class DualModeSparkleUserDriver: NSObject {
    enum Mode: Equatable {
        case local
        case remote
    }

    private let standardDriver: SPUStandardUserDriver
    private let bundlePath: String
    private let authChecker: any HostUpdateInstallAuthorizationChecking

    var onRemoteEvent: (@MainActor (HostRemoteUpdateEvent) -> Void)?
    var onBeforeRelaunch: (@MainActor (HostUpdateVersionInfo) async -> Bool)?

    private(set) var mode: Mode = .local
    private(set) var stagedCandidate: HostUpdateVersionInfo?
    private(set) var didStartRelaunchHandoff = false

    private var stagedInstallationType: String?
    private var checkCancellation: (() -> Void)?
    private var downloadCancellation: (() -> Void)?
    private var pendingFoundReply: ((SPUUserUpdateChoice) -> Void)?
    private var pendingReadyReply: ((SPUUserUpdateChoice) -> Void)?
    private var installApprovedCandidate: HostUpdateVersionInfo?
    private var expectedDownloadBytes: UInt64 = 0
    private var receivedDownloadBytes: UInt64 = 0
    private var lastDownloadPercent: UInt8?
    private var lastExtractPercent: UInt8?
    private var didCancelRemoteFlow = false
    private var didEmitTerminalRemoteEvent = false
    private var relaunchPrepTask: Task<Void, Never>?

    var isRemoteActive: Bool {
        mode == .remote
    }

    init(
        hostBundle: Bundle = .main,
        authChecker: any HostUpdateInstallAuthorizationChecking = SystemHostUpdateAuthChecker()
    ) {
        standardDriver = SPUStandardUserDriver(hostBundle: hostBundle, delegate: nil)
        bundlePath = hostBundle.bundlePath
        self.authChecker = authChecker
        super.init()
    }

    func beginRemoteSession() {
        resetRemoteCallbacks()
        mode = .remote
        didCancelRemoteFlow = false
        didEmitTerminalRemoteEvent = false
        didStartRelaunchHandoff = false
    }

    func beginLocalSession() {
        guard mode != .remote else {
            return
        }
        mode = .local
    }

    func approveRemoteInstall(expected: HostUpdateVersionInfo) -> HostUpdateFailureReason? {
        guard mode == .remote,
              let staged = stagedCandidate,
              staged == expected,
              let reply = pendingFoundReply
        else {
            return .versionMismatch
        }
        let installType = stagedInstallationType ?? "application"
        if authChecker.requiresAdminAuthorization(bundlePath: bundlePath, installationType: installType) {
            pendingFoundReply = nil
            didEmitTerminalRemoteEvent = true
            resetRemoteCallbacks()
            reply(.dismiss)
            return .requiresAdminAuth
        }
        installApprovedCandidate = staged
        pendingFoundReply = nil
        reply(.install)
        return nil
    }

    @discardableResult
    func cancelRemoteSession() -> Bool {
        guard mode == .remote else {
            return false
        }
        didCancelRemoteFlow = true
        relaunchPrepTask?.cancel()
        relaunchPrepTask = nil
        if let cancelCheck = checkCancellation {
            checkCancellation = nil
            cancelCheck()
        }
        if let cancelDownload = downloadCancellation {
            downloadCancellation = nil
            cancelDownload()
        }
        if let foundReply = pendingFoundReply {
            pendingFoundReply = nil
            foundReply(.dismiss)
        }
        if let readyReply = pendingReadyReply {
            pendingReadyReply = nil
            readyReply(.skip)
        }
        resetRemoteCallbacks()
        return true
    }

    func handleUpdateCycleFinished(error: NSError?) {
        guard mode == .remote else {
            return
        }
        if let error, !didEmitTerminalRemoteEvent, !didStartRelaunchHandoff {
            let reason = SparkleErrorClassifier.failureReason(for: error)
            if reason == .cancelled, didCancelRemoteFlow {
                finishRemoteSession()
                return
            }
            emitTerminalRemoteEvent(.failed(reason))
            return
        }
        if !didStartRelaunchHandoff {
            finishRemoteSession()
        }
    }

    func postponeRemoteRelaunchIfNeeded(
        for item: SUAppcastItem,
        installHandler: @escaping @Sendable () -> Void
    ) -> Bool {
        guard mode == .remote, !didStartRelaunchHandoff else {
            return false
        }
        let candidate = stagedCandidate ?? (try? HostUpdateVersionInfo(
            version: item.displayVersionString,
            build: item.versionString
        ))
        guard let candidate, installApprovedCandidate == candidate, !didCancelRemoteFlow else {
            return true
        }
        relaunchPrepTask?.cancel()
        relaunchPrepTask = Task { @MainActor [weak self] in
            guard let self else {
                return
            }
            let allowed = await self.onBeforeRelaunch?(candidate) ?? false
            guard !Task.isCancelled, self.mode == .remote, !self.didCancelRemoteFlow, allowed else {
                return
            }
            self.didStartRelaunchHandoff = true
            installHandler()
        }
        return true
    }

    private func emitTerminalRemoteEvent(_ event: HostRemoteUpdateEvent) {
        didEmitTerminalRemoteEvent = true
        let handler = onRemoteEvent
        finishRemoteSession()
        handler?(event)
    }

    private func finishRemoteSession() {
        resetRemoteCallbacks()
        mode = .local
    }

    private func resetRemoteCallbacks() {
        relaunchPrepTask?.cancel()
        relaunchPrepTask = nil
        checkCancellation = nil
        downloadCancellation = nil
        pendingFoundReply = nil
        pendingReadyReply = nil
        stagedCandidate = nil
        stagedInstallationType = nil
        installApprovedCandidate = nil
        expectedDownloadBytes = 0
        receivedDownloadBytes = 0
        lastDownloadPercent = nil
        lastExtractPercent = nil
    }
}

extension DualModeSparkleUserDriver: SPUUserDriver {
    func show(_ request: SPUUpdatePermissionRequest, reply: @escaping (SUUpdatePermissionResponse) -> Void) {
        if mode == .remote {
            reply(SUUpdatePermissionResponse(automaticUpdateChecks: true, sendSystemProfile: false))
            return
        }
        standardDriver.show(request, reply: reply)
    }

    func showUserInitiatedUpdateCheck(cancellation: @escaping () -> Void) {
        if mode == .remote {
            checkCancellation = cancellation
            onRemoteEvent?(.checking)
            return
        }
        standardDriver.showUserInitiatedUpdateCheck(cancellation: cancellation)
    }

    func showUpdateFound(
        with appcastItem: SUAppcastItem,
        state: SPUUserUpdateState,
        reply: @escaping (SPUUserUpdateChoice) -> Void
    ) {
        guard mode == .remote else {
            standardDriver.showUpdateFound(with: appcastItem, state: state, reply: reply)
            return
        }
        handleRemoteUpdateFound(
            candidate: SparkleUpdateCandidate(
                displayVersion: appcastItem.displayVersionString,
                buildVersion: appcastItem.versionString,
                releaseNotesHTML: appcastItem.itemDescription,
                installationType: appcastItem.installationType,
                isInformationOnly: appcastItem.isInformationOnlyUpdate
            ),
            reply: reply
        )
    }

    func handleRemoteUpdateFound(
        candidate rawCandidate: SparkleUpdateCandidate,
        reply: @escaping (SPUUserUpdateChoice) -> Void
    ) {
        checkCancellation = nil
        if didCancelRemoteFlow {
            reply(.dismiss)
            return
        }
        guard !rawCandidate.isInformationOnly,
              let candidate = try? HostUpdateVersionInfo(
                  version: rawCandidate.displayVersion,
                  build: rawCandidate.buildVersion
              )
        else {
            reply(.dismiss)
            emitTerminalRemoteEvent(.failed(.installFailed))
            return
        }
        let notes = HostRemoteUpdateReleaseNotes.sanitize(rawCandidate.releaseNotesHTML ?? "")
        guard let available = try? HostUpdateAvailableInfo(available: candidate, releaseNotesSummary: notes) else {
            reply(.dismiss)
            emitTerminalRemoteEvent(.failed(.installFailed))
            return
        }
        stagedCandidate = candidate
        stagedInstallationType = rawCandidate.installationType
        pendingFoundReply = reply
        onRemoteEvent?(.available(available))
    }

    func showUpdateReleaseNotes(with downloadData: SPUDownloadData) {
        guard mode == .remote else {
            standardDriver.showUpdateReleaseNotes(with: downloadData)
            return
        }
        guard pendingFoundReply != nil,
              let candidate = stagedCandidate,
              let rawText = String(data: downloadData.data, encoding: .utf8)
        else {
            return
        }
        let notes = HostRemoteUpdateReleaseNotes.sanitize(rawText)
        if let available = try? HostUpdateAvailableInfo(available: candidate, releaseNotesSummary: notes) {
            onRemoteEvent?(.available(available))
        }
    }

    func showUpdateReleaseNotesFailedToDownloadWithError(_ error: any Error) {
        if mode == .local {
            standardDriver.showUpdateReleaseNotesFailedToDownloadWithError(error)
        }
    }

    func showUpdateNotFoundWithError(_ error: any Error, acknowledgement: @escaping () -> Void) {
        guard mode == .remote else {
            standardDriver.showUpdateNotFoundWithError(error, acknowledgement: acknowledgement)
            return
        }
        checkCancellation = nil
        acknowledgement()
        if didCancelRemoteFlow {
            return
        }
        if SparkleErrorClassifier.isUpToDateNoUpdateError(error as NSError) {
            emitTerminalRemoteEvent(.upToDate)
        } else {
            emitTerminalRemoteEvent(.unavailable(.installFailed))
        }
    }

    func showUpdaterError(_ error: any Error, acknowledgement: @escaping () -> Void) {
        guard mode == .remote else {
            standardDriver.showUpdaterError(error, acknowledgement: acknowledgement)
            return
        }
        checkCancellation = nil
        downloadCancellation = nil
        acknowledgement()
        if didCancelRemoteFlow {
            return
        }
        let reason = SparkleErrorClassifier.failureReason(for: error as NSError)
        emitTerminalRemoteEvent(.failed(reason))
    }

    func showDownloadInitiated(cancellation: @escaping () -> Void) {
        guard mode == .remote else {
            standardDriver.showDownloadInitiated(cancellation: cancellation)
            return
        }
        if didCancelRemoteFlow {
            cancellation()
            return
        }
        downloadCancellation = cancellation
        expectedDownloadBytes = 0
        receivedDownloadBytes = 0
        lastDownloadPercent = 0
        onRemoteEvent?(.downloading(progressPercent: 0))
    }

    func showDownloadDidReceiveExpectedContentLength(_ expectedContentLength: UInt64) {
        guard mode == .remote else {
            standardDriver.showDownloadDidReceiveExpectedContentLength(expectedContentLength)
            return
        }
        guard !didCancelRemoteFlow else {
            return
        }
        expectedDownloadBytes = expectedContentLength
    }

    func showDownloadDidReceiveData(ofLength length: UInt64) {
        guard mode == .remote else {
            standardDriver.showDownloadDidReceiveData(ofLength: length)
            return
        }
        guard !didCancelRemoteFlow else {
            return
        }
        receivedDownloadBytes = receivedDownloadBytes.addingReportingOverflow(length).partialValue
        let percent: UInt8
        if expectedDownloadBytes > 0 {
            let (scaled, overflow) = receivedDownloadBytes.multipliedReportingOverflow(by: 100)
            let ratio = overflow ? 100 : min(100, scaled / expectedDownloadBytes)
            percent = UInt8(ratio)
        } else {
            percent = 0
        }
        if lastDownloadPercent != percent {
            lastDownloadPercent = percent
            onRemoteEvent?(.downloading(progressPercent: percent))
        }
    }

    func showDownloadDidStartExtractingUpdate() {
        guard mode == .remote else {
            standardDriver.showDownloadDidStartExtractingUpdate()
            return
        }
        downloadCancellation = nil
        guard !didCancelRemoteFlow else {
            return
        }
        lastExtractPercent = 0
        onRemoteEvent?(.extracting(progressPercent: 0))
    }

    func showExtractionReceivedProgress(_ progress: Double) {
        guard mode == .remote else {
            standardDriver.showExtractionReceivedProgress(progress)
            return
        }
        guard !didCancelRemoteFlow else {
            return
        }
        let clamped = progress.isFinite ? max(0, min(1, progress)) : 0
        let percent = UInt8((clamped * 100.0).rounded())
        if lastExtractPercent != percent {
            lastExtractPercent = percent
            onRemoteEvent?(.extracting(progressPercent: percent))
        }
    }

    func showReady(toInstallAndRelaunch reply: @escaping (SPUUserUpdateChoice) -> Void) {
        guard mode == .remote else {
            standardDriver.showReady(toInstallAndRelaunch: reply)
            return
        }
        downloadCancellation = nil
        guard !didCancelRemoteFlow,
              let candidate = stagedCandidate,
              installApprovedCandidate == candidate
        else {
            reply(.skip)
            return
        }
        let installType = stagedInstallationType ?? "application"
        if authChecker.requiresAdminAuthorization(bundlePath: bundlePath, installationType: installType) {
            reply(.skip)
            emitTerminalRemoteEvent(.failed(.requiresAdminAuth))
            return
        }
        onRemoteEvent?(.readyToInstall(candidate))
        onRemoteEvent?(.installing(candidate))
        pendingReadyReply = reply
        relaunchPrepTask?.cancel()
        relaunchPrepTask = Task { @MainActor [weak self] in
            guard let self else {
                return
            }
            let allowed = await self.onBeforeRelaunch?(candidate) ?? false
            guard let readyReply = self.pendingReadyReply else {
                return
            }
            self.pendingReadyReply = nil
            guard !Task.isCancelled, self.mode == .remote, !self.didCancelRemoteFlow, allowed else {
                readyReply(.skip)
                self.finishRemoteSession()
                return
            }
            self.didStartRelaunchHandoff = true
            readyReply(.install)
        }
    }

    func showInstallingUpdate(
        withApplicationTerminated applicationTerminated: Bool,
        retryTerminatingApplication: @escaping () -> Void
    ) {
        guard mode == .remote else {
            standardDriver.showInstallingUpdate(
                withApplicationTerminated: applicationTerminated,
                retryTerminatingApplication: retryTerminatingApplication
            )
            return
        }
        if let candidate = stagedCandidate, !didStartRelaunchHandoff {
            onRemoteEvent?(.installing(candidate))
        }
    }

    func showUpdateInstalledAndRelaunched(_ relaunched: Bool, acknowledgement: @escaping () -> Void) {
        guard mode == .remote else {
            standardDriver.showUpdateInstalledAndRelaunched(relaunched, acknowledgement: acknowledgement)
            return
        }
        acknowledgement()
        finishRemoteSession()
    }

    func dismissUpdateInstallation() {
        guard mode == .remote else {
            standardDriver.dismissUpdateInstallation()
            return
        }
        if !didStartRelaunchHandoff {
            finishRemoteSession()
        }
    }

    func showUpdateInFocus() {
        if mode == .local {
            standardDriver.showUpdateInFocus()
        }
    }
}
