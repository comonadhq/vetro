import CoreProtocol
import Foundation
import Sparkle

extension SparkleHostUpdateController {
    func startPreflightVerificationAndAuthorizedHandoff(
        staged: HostUpdateVersionInfo,
        fileURL: URL,
        publicEDKeyBase64: String,
        edSignature: String
    ) {
        remotePhase = .preflightVerifying(expected: staged)
        didCancelRemote = false
        didEmitTerminalRemoteEvent = false
        allowSparkleRelaunch = false
        needsCancelStagedInstaller = false
        deferredHandoffFailureReason = nil
        expectedEdSignatureBase64 = edSignature
        expectedArchiveSHA256 = nil

        let request = HostUpdatePreflightRequest(
            expectedVersion: staged,
            fileURL: fileURL,
            expectedEdPublicKeyBase64: publicEDKeyBase64,
            expectedEdSignatureBase64: edSignature,
            hostBundleURL: hostBundleURL,
            hostBundleIdentifier: hostBundleIdentifier
        )
        preflightTask?.cancel()
        preflightTask = Task { @MainActor [weak self] in
            guard let self else {
                return
            }
            let outcome = await self.preflightVerifier.downloadAndVerify(request) { [weak self] stage, percent in
                Task { @MainActor [weak self] in
                    guard let self,
                          !self.didCancelRemote,
                          self.remotePhase == .preflightVerifying(expected: staged)
                    else {
                        return
                    }
                    switch stage {
                    case .downloading:
                        self.onRemoteEvent?(.downloading(progressPercent: percent))
                    case .extracting:
                        self.onRemoteEvent?(.extracting(progressPercent: percent))
                    }
                }
            }
            guard !Task.isCancelled,
                  !self.didCancelRemote,
                  self.remotePhase == .preflightVerifying(expected: staged)
            else {
                return
            }
            await self.handlePreflightOutcome(outcome, staged: staged, edSignature: edSignature)
        }
    }

    private func handlePreflightOutcome(
        _ outcome: HostUpdatePreflightOutcome,
        staged: HostUpdateVersionInfo,
        edSignature: String
    ) async {
        switch outcome {
        case .signatureInvalid:
            didEmitTerminalRemoteEvent = true
            finishRemoteFlowAndRestoreSettings()
            onRemoteEvent?(.failed(.signatureInvalid))
        case .networkError:
            didEmitTerminalRemoteEvent = true
            finishRemoteFlowAndRestoreSettings()
            onRemoteEvent?(.failed(.networkError))
        case .installFailed:
            didEmitTerminalRemoteEvent = true
            finishRemoteFlowAndRestoreSettings()
            onRemoteEvent?(.failed(.installFailed))
        case let .verified(archiveSHA256):
            await authorizeAndLaunchSilentSparkleInstall(
                staged: staged,
                edSignature: edSignature,
                archiveSHA256: archiveSHA256
            )
        }
    }

    private func authorizeAndLaunchSilentSparkleInstall(
        staged: HostUpdateVersionInfo,
        edSignature: String,
        archiveSHA256: Data
    ) async {
        onRemoteEvent?(.readyToInstall(staged))
        onRemoteEvent?(.installing(staged))
        let allowed = await onBeforeRelaunch?(staged) ?? false
        guard !Task.isCancelled,
              !didCancelRemote,
              allowed,
              remotePhase == .preflightVerifying(expected: staged),
              let updater,
              let userDriver
        else {
            if !didCancelRemote, remotePhase == .preflightVerifying(expected: staged) {
                finishRemoteFlowAndRestoreSettings()
            }
            return
        }
        guard !updater.sessionInProgress, updater.allowsAutomaticUpdates else {
            finishRemoteFlowAndRestoreSettings()
            await onRelaunchHandoffFailed?(updater.sessionInProgress ? .busy : .unconfigured)
            return
        }
        savedAutoDownloadSetting = updater.automaticallyDownloadsUpdates
        updater.automaticallyDownloadsUpdates = true
        installStartedAt = Date()
        expectedEdSignatureBase64 = edSignature
        expectedArchiveSHA256 = archiveSHA256
        allowSparkleRelaunch = true
        didStartRelaunchHandoff = true
        deferredHandoffFailureReason = nil
        remotePhase = .silentInstalling(expected: staged)
        userDriver.beginRemoteSession(.silentInstall)
        updater.checkForUpdatesInBackground()
    }

    func handleProbedUpdateFound(candidate: SparkleUpdateCandidate) {
        guard remotePhase == .probingCheck, !didCancelRemote else {
            return
        }
        guard !candidate.isInformationOnly,
              !candidate.isMajorUpgrade,
              candidate.installationType.lowercased() == "application",
              candidate.fileURL?.scheme?.lowercased() == "https",
              let version = try? HostUpdateVersionInfo(
                  version: candidate.displayVersion,
                  build: candidate.buildVersion
              )
        else {
            didEmitTerminalRemoteEvent = true
            remotePhase = .idle
            onRemoteEvent?(.failed(.installFailed))
            return
        }
        guard SystemHostUpdateSignatureVerifier.isValidBase64Ed25519Signature(candidate.edSignatureBase64) else {
            didEmitTerminalRemoteEvent = true
            remotePhase = .idle
            onRemoteEvent?(.failed(.signatureInvalid))
            return
        }
        let notes = HostRemoteUpdateReleaseNotes.sanitize(candidate.releaseNotesHTML ?? "")
        guard let available = try? HostUpdateAvailableInfo(available: version, releaseNotesSummary: notes) else {
            didEmitTerminalRemoteEvent = true
            remotePhase = .idle
            onRemoteEvent?(.failed(.installFailed))
            return
        }
        remotePhase = .awaitingInstallApproval(candidate, version)
        onRemoteEvent?(.available(available))
    }

    func handleProbedUpdateNotFound(error: NSError) {
        guard remotePhase == .probingCheck, !didCancelRemote else {
            return
        }
        didEmitTerminalRemoteEvent = true
        remotePhase = .idle
        if SparkleErrorClassifier.isUpToDateNoUpdateError(error) {
            onRemoteEvent?(.upToDate)
        } else {
            onRemoteEvent?(.unavailable(.installFailed))
        }
    }

    func handleSilentInstallReadyForQuit(
        candidate: HostUpdateVersionInfo,
        installHandler: @escaping @Sendable () -> Void
    ) -> Bool {
        guard case let .silentInstalling(expected) = remotePhase else {
            return false
        }
        guard didStartRelaunchHandoff,
              allowSparkleRelaunch,
              !didCancelRemote,
              candidate == expected,
              verifyDualSignature(for: expected)
        else {
            restoreAutoDownloadSettingIfSaved()
            allowSparkleRelaunch = false
            needsCancelStagedInstaller = true
            deferredHandoffFailureReason = deferredHandoffFailureReason ?? .signatureInvalid
            return false
        }
        restoreAutoDownloadSettingIfSaved()
        installHandler()
        return true
    }

    func handleUpdateCycleFinished(updateCheck: SPUUpdateCheck, error: NSError?) {
        guard remotePhase != .idle || userDriver?.isRemoteActive == true else {
            return
        }
        if needsCancelStagedInstaller, let updater, let userDriver {
            needsCancelStagedInstaller = false
            remotePhase = .cancellingStagedInstaller
            userDriver.beginRemoteSession(.cancellingInstaller)
            updater.checkForUpdates()
            return
        }
        if case .awaitingInstallApproval = remotePhase,
           updateCheck == .updateInformation,
           !didCancelRemote {
            return
        }
        if didStartRelaunchHandoff {
            let reason = deferredHandoffFailureReason
                ?? error.map(SparkleErrorClassifier.failureReason(for:))
                ?? .installFailed
            finishRemoteFlowAndRestoreSettings()
            Task { @MainActor [weak self] in
                await self?.onRelaunchHandoffFailed?(reason)
            }
            return
        }
        if let error, !didEmitTerminalRemoteEvent, !didCancelRemote {
            let reason = SparkleErrorClassifier.failureReason(for: error)
            didEmitTerminalRemoteEvent = true
            finishRemoteFlowAndRestoreSettings()
            if error.domain == SUSparkleErrorDomain,
               error.code == Int(SUError.noUpdateError.rawValue),
               SparkleErrorClassifier.isUpToDateNoUpdateError(error) {
                onRemoteEvent?(.upToDate)
            } else {
                onRemoteEvent?(.failed(reason))
            }
            return
        }
        finishRemoteFlowAndRestoreSettings()
    }

    func wireUserDriverCallbacks(_ driver: DualModeSparkleUserDriver) {
        driver.onSilentInstallAuthRequired = { [weak self] in
            guard let self else {
                return
            }
            if self.didStartRelaunchHandoff {
                self.deferredHandoffFailureReason = .requiresAdminAuth
                return
            }
            guard !self.didCancelRemote, !self.didEmitTerminalRemoteEvent else {
                return
            }
            self.didEmitTerminalRemoteEvent = true
            self.onRemoteEvent?(.failed(.requiresAdminAuth))
        }
        driver.onUnexpectedRemoteStageFailure = { [weak self] reason in
            guard let self else {
                return
            }
            if self.didStartRelaunchHandoff {
                self.deferredHandoffFailureReason = reason
                return
            }
            guard !self.didCancelRemote, !self.didEmitTerminalRemoteEvent else {
                return
            }
            self.didEmitTerminalRemoteEvent = true
            self.onRemoteEvent?(.failed(reason))
        }
    }

    func restoreAutoDownloadSettingIfSaved() {
        if let saved = savedAutoDownloadSetting, let updater {
            updater.automaticallyDownloadsUpdates = saved
        }
        savedAutoDownloadSetting = nil
    }

    func finishRemoteFlowAndRestoreSettings() {
        preflightTask?.cancel()
        preflightTask = nil
        restoreAutoDownloadSettingIfSaved()
        remotePhase = .idle
        didStartRelaunchHandoff = false
        didCancelRemote = false
        allowSparkleRelaunch = false
        needsCancelStagedInstaller = false
        installStartedAt = nil
        expectedEdSignatureBase64 = nil
        expectedArchiveSHA256 = nil
        deferredHandoffFailureReason = nil
        userDriver?.endRemoteSession()
    }

    func verifyDownloadedArchiveBeforeExtraction() -> Bool {
        guard case let .ready(_, publicEDKeyBase64) = availability,
              let expectedSHA256 = expectedArchiveSHA256,
              let edSignature = expectedEdSignatureBase64,
              SystemHostUpdateSignatureVerifier.isValidBase64Ed25519Signature(edSignature)
        else {
            return false
        }
        let input = HostUpdateDownloadedArchiveCheckInput(
            bundleIdentifier: hostBundleIdentifier,
            expectedArchiveSHA256: expectedSHA256,
            expectedEdPublicKeyBase64: publicEDKeyBase64,
            expectedEdSignatureBase64: edSignature,
            minimumModifiedAt: installStartedAt ?? Date()
        )
        return signatureVerifier.verifyAndPurgeUnverifiedPersistentDownloads(input)
    }

    func verifyDualSignature(for expected: HostUpdateVersionInfo) -> Bool {
        guard case let .ready(_, publicEDKeyBase64) = availability,
              let edSignature = expectedEdSignatureBase64,
              SystemHostUpdateSignatureVerifier.isValidBase64Ed25519Signature(edSignature)
        else {
            return false
        }
        let input = HostUpdateStagedVerificationInput(
            expectedVersion: expected,
            expectedEdPublicKeyBase64: publicEDKeyBase64,
            expectedEdSignatureBase64: edSignature,
            expectedArchiveSHA256: expectedArchiveSHA256,
            hostBundleURL: hostBundleURL,
            hostBundleIdentifier: hostBundleIdentifier,
            minimumModifiedAt: installStartedAt ?? Date()
        )
        return signatureVerifier.verifyStagedUpdate(input) == .verified
    }
}

extension SparkleHostUpdateController: SPUUpdaterDelegate {
    nonisolated func allowedChannels(for _: SPUUpdater) -> Set<String> {
        let includeBeta = betaChannelLock.withLock { $0 }
        let channel: HostUpdateChannel = includeBeta ? .beta : .stable
        return channel.allowedSparkleChannels
    }

    func updater(_: SPUUpdater, mayPerform updateCheck: SPUUpdateCheck) throws {
        guard let userDriver, userDriver.isRemoteActive else {
            return
        }
        let allowed = switch remotePhase {
        case .idle, .awaitingInstallApproval, .preflightVerifying:
            false
        case .probingCheck:
            updateCheck == .updateInformation
        case .silentInstalling:
            updateCheck == .updatesInBackground
        case .cancellingStagedInstaller:
            updateCheck == .updates
        }
        if !allowed {
            throw NSError(
                domain: SUSparkleErrorDomain,
                code: Int(SUError.installationCanceledError.rawValue),
                userInfo: [NSLocalizedDescriptionKey: "Deferred while remote update session is active."]
            )
        }
    }

    func updater(_: SPUUpdater, didFindValidUpdate item: SUAppcastItem) {
        handleProbedUpdateFound(candidate: SparkleUpdateCandidate(item: item))
    }

    func updaterDidNotFindUpdate(_: SPUUpdater, error: any Error) {
        handleProbedUpdateNotFound(error: error as NSError)
    }

    func updater(
        _: SPUUpdater,
        shouldProceedWithUpdate item: SUAppcastItem,
        updateCheck _: SPUUpdateCheck
    ) throws {
        guard case let .silentInstalling(expected) = remotePhase else {
            return
        }
        if didCancelRemote || !didStartRelaunchHandoff {
            throw NSError(
                domain: SUSparkleErrorDomain,
                code: Int(SUError.installationCanceledError.rawValue),
                userInfo: [NSLocalizedDescriptionKey: "Remote update was cancelled."]
            )
        }
        let candidate = try? HostUpdateVersionInfo(
            version: item.displayVersionString,
            build: item.versionString
        )
        let candidateEdSig = SparkleUpdateCandidate(item: item).edSignatureBase64
        guard candidate == expected,
              !item.isInformationOnlyUpdate,
              !item.isMajorUpgrade,
              item.installationType.lowercased() == "application",
              item.fileURL?.scheme?.lowercased() == "https",
              candidateEdSig == expectedEdSignatureBase64,
              SystemHostUpdateSignatureVerifier.isValidBase64Ed25519Signature(candidateEdSig)
        else {
            throw NSError(
                domain: SUSparkleErrorDomain,
                code: Int(SUError.validationError.rawValue),
                userInfo: [NSLocalizedDescriptionKey: "Appcast item no longer matches expected release."]
            )
        }
    }

    func updater(_: SPUUpdater, didDownloadUpdate _: SUAppcastItem) {
        guard case .silentInstalling = remotePhase, didStartRelaunchHandoff, !didCancelRemote else {
            return
        }
        if !verifyDownloadedArchiveBeforeExtraction() {
            allowSparkleRelaunch = false
            deferredHandoffFailureReason = .signatureInvalid
        }
    }

    func updater(
        _: SPUUpdater,
        willInstallUpdateOnQuit item: SUAppcastItem,
        immediateInstallationBlock immediateInstallHandler: @escaping () -> Void
    ) -> Bool {
        guard let candidate = try? HostUpdateVersionInfo(
            version: item.displayVersionString,
            build: item.versionString
        ) else {
            restoreAutoDownloadSettingIfSaved()
            allowSparkleRelaunch = false
            needsCancelStagedInstaller = true
            deferredHandoffFailureReason = deferredHandoffFailureReason ?? .signatureInvalid
            return false
        }
        let boxed = SendableRelaunchBox(immediateInstallHandler)
        return handleSilentInstallReadyForQuit(candidate: candidate) {
            Task { @MainActor in
                boxed.invoke()
            }
        }
    }

    func updaterShouldRelaunchApplication(_: SPUUpdater) -> Bool {
        guard userDriver?.isRemoteActive == true else {
            return true
        }
        return allowSparkleRelaunch
    }

    func updater(_: SPUUpdater, didFinishUpdateCycleFor updateCheck: SPUUpdateCheck, error: (any Error)?) {
        handleUpdateCycleFinished(updateCheck: updateCheck, error: error as NSError?)
    }
}

final class SendableRelaunchBox: @unchecked Sendable {
    private let block: () -> Void

    init(_ block: @escaping () -> Void) {
        self.block = block
    }

    @MainActor
    func invoke() {
        block()
    }
}
