import CoreProtocol
import Foundation
import Sparkle

extension SparkleHostUpdateController {
    func startPreflightVerificationAndAuthorizedHandoff(
        attemptID: UUID,
        staged: HostUpdateVersionInfo,
        fileURL: URL,
        publicEDKeyBase64: String,
        edSignature: String
    ) {
        remotePhase = .preflightVerifying(expected: staged)
        activeAttemptID = attemptID
        didCommitInstall = false
        didStartRelaunchHandoff = false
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
                          self.activeAttemptID == attemptID,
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
                  self.activeAttemptID == attemptID,
                  !self.didCancelRemote,
                  self.remotePhase == .preflightVerifying(expected: staged)
            else {
                if case let .verified(archive) = outcome {
                    archive.cleanupStagingDirectory()
                }
                return
            }
            await self.handlePreflightOutcome(
                outcome,
                attemptID: attemptID,
                staged: staged,
                edSignature: edSignature
            )
        }
    }

    private func handlePreflightOutcome(
        _ outcome: HostUpdatePreflightOutcome,
        attemptID: UUID,
        staged: HostUpdateVersionInfo,
        edSignature: String
    ) async {
        guard activeAttemptID == attemptID else {
            if case let .verified(archive) = outcome {
                archive.cleanupStagingDirectory()
            }
            return
        }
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
        case let .verified(archive):
            await authorizeAndLaunchSilentSparkleInstall(
                attemptID: attemptID,
                staged: staged,
                edSignature: edSignature,
                verifiedArchive: archive
            )
        }
    }

    private func authorizeAndLaunchSilentSparkleInstall(
        attemptID: UUID,
        staged: HostUpdateVersionInfo,
        edSignature: String,
        verifiedArchive: HostUpdateVerifiedArchive
    ) async {
        let committed = await onBeforeRelaunch?(attemptID, staged) ?? false
        guard committed else {
            verifiedArchive.cleanupStagingDirectory()
            if activeAttemptID == attemptID,
               !didCancelRemote,
               remotePhase == .preflightVerifying(expected: staged) {
                finishRemoteFlowAndRestoreSettings()
            }
            return
        }
        guard activeAttemptID == attemptID,
              !Task.isCancelled,
              !didCancelRemote,
              remotePhase == .preflightVerifying(expected: staged),
              let updater,
              let userDriver
        else {
            verifiedArchive.cleanupStagingDirectory()
            if activeAttemptID == attemptID || activeAttemptID == nil {
                finishRemoteFlowAndRestoreSettings()
            }
            await onCommittedPreparationFailed?(.installFailed)
            return
        }
        guard !updater.sessionInProgress, updater.allowsAutomaticUpdates else {
            verifiedArchive.cleanupStagingDirectory()
            let reason: HostUpdateFailureReason = updater.sessionInProgress ? .busy : .unconfigured
            finishRemoteFlowAndRestoreSettings()
            await onCommittedPreparationFailed?(reason)
            return
        }
        var loopbackServer: HostUpdateLoopbackArchiveServer?
        if let archiveFileURL = verifiedArchive.archiveFileURL {
            guard let startedServer = HostUpdateLoopbackArchiveServer.start(archiveFileURL: archiveFileURL) else {
                verifiedArchive.cleanupStagingDirectory()
                finishRemoteFlowAndRestoreSettings()
                await onCommittedPreparationFailed?(.installFailed)
                return
            }
            loopbackServer = startedServer
        }
        didCommitInstall = true
        didStartRelaunchHandoff = false
        allowSparkleRelaunch = false
        needsCancelStagedInstaller = false
        deferredHandoffFailureReason = nil
        savedAutoDownloadSetting = updater.automaticallyDownloadsUpdates
        updater.automaticallyDownloadsUpdates = true
        installStartedAt = Date()
        downloadStartedAt = nil
        preDownloadPersistentTokens = nil
        didVerifySparkleDownload = false
        expectedEdSignatureBase64 = edSignature
        expectedArchiveSHA256 = verifiedArchive.archiveSHA256
        verifiedPreflightArchive = verifiedArchive
        loopbackArchiveServer = loopbackServer
        remotePhase = .silentInstalling(expected: staged)
        onRemoteEvent?(.readyToInstall(staged))
        userDriver.beginRemoteSession(.silentInstall)
        updater.checkForUpdatesInBackground()
    }

    func handleProbedUpdateFound(candidate: SparkleUpdateCandidate) {
        guard remotePhase == .probingCheck, !didCancelRemote else {
            return
        }
        guard !candidate.isInformationOnly,
              !candidate.isMajorUpgrade,
              !candidate.isDeltaUpdate,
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
        guard didCommitInstall,
              !didCancelRemote,
              didVerifySparkleDownload,
              deferredHandoffFailureReason == nil,
              candidate == expected,
              verifyDualSignature(for: expected)
        else {
            restoreAutoDownloadSettingIfSaved()
            allowSparkleRelaunch = false
            needsCancelStagedInstaller = true
            if !didCancelRemote {
                deferredHandoffFailureReason = deferredHandoffFailureReason ?? .signatureInvalid
            }
            return false
        }
        remotePhase = .relaunching(expected: expected)
        relaunchTeardownTask = Task { @MainActor [weak self] in
            await self?.finishRelaunchTeardownAndInvokeInstall(expected: expected, installHandler: installHandler)
        }
        return true
    }

    private func finishRelaunchTeardownAndInvokeInstall(
        expected: HostUpdateVersionInfo,
        installHandler: @escaping @Sendable () -> Void
    ) async {
        await onFinishRelaunchTeardown?(expected)
        relaunchTeardownTask = nil
        guard remotePhase == .relaunching(expected: expected),
              didCommitInstall,
              !didCancelRemote,
              !Task.isCancelled,
              updater != nil
        else {
            restoreAutoDownloadSettingIfSaved()
            allowSparkleRelaunch = false
            didStartRelaunchHandoff = true
            deferredHandoffFailureReason = .installFailed
            if updater?.sessionInProgress == true {
                needsCancelStagedInstaller = true
                installHandler()
            } else {
                finishRemoteFlowAndRestoreSettings()
                await onRelaunchHandoffFailed?(.installFailed)
            }
            return
        }
        didStartRelaunchHandoff = true
        allowSparkleRelaunch = true
        restoreAutoDownloadSettingIfSaved()
        installHandler()
    }

    func handleUpdateCycleFinished(updateCheck: SPUUpdateCheck, error: NSError?) {
        guard remotePhase != .idle || userDriver?.isRemoteActive == true else {
            return
        }
        if needsCancelStagedInstaller, let updater, let userDriver {
            if deferredHandoffFailureReason == nil, let error {
                deferredHandoffFailureReason = SparkleErrorClassifier.failureReason(for: error)
            }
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
        let isRelaunchingPhase = if case .relaunching = remotePhase { true } else { false }
        if didStartRelaunchHandoff || isRelaunchingPhase {
            completeFailedRelaunchHandoff(error: error)
            return
        }
        if didCommitInstall {
            completeFailedCommittedPreparation(error: error)
            return
        }
        completeUncommittedUpdateCycle(error: error)
    }

    private func completeFailedRelaunchHandoff(error: NSError?) {
        let reason = deferredHandoffFailureReason
            ?? error.map(SparkleErrorClassifier.failureReason(for:))
            ?? .installFailed
        finishRemoteFlowAndRestoreSettings()
        Task { @MainActor [weak self] in
            await self?.onRelaunchHandoffFailed?(reason)
        }
    }

    private func completeFailedCommittedPreparation(error: NSError?) {
        let reason = deferredHandoffFailureReason
            ?? error.map(SparkleErrorClassifier.failureReason(for:))
            ?? .installFailed
        let onFailure = onCommittedPreparationFailed
        didEmitTerminalRemoteEvent = true
        finishRemoteFlowAndRestoreSettings()
        if let onFailure {
            Task { @MainActor in
                await onFailure(reason)
            }
        } else {
            onRemoteEvent?(.failed(reason))
        }
    }

    private func completeUncommittedUpdateCycle(error: NSError?) {
        if !didEmitTerminalRemoteEvent, !didCancelRemote {
            if let deferredReason = deferredHandoffFailureReason {
                didEmitTerminalRemoteEvent = true
                finishRemoteFlowAndRestoreSettings()
                onRemoteEvent?(.failed(deferredReason))
                return
            }
            if let error {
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
        }
        finishRemoteFlowAndRestoreSettings()
    }

    func wireUserDriverCallbacks(_ driver: DualModeSparkleUserDriver) {
        driver.onSilentInstallAuthRequired = { [weak self] in
            guard let self else {
                return
            }
            if self.didStartRelaunchHandoff || self.didCommitInstall {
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
            if self.didStartRelaunchHandoff || self.didCommitInstall {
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
        relaunchTeardownTask = nil
        cleanupLoopbackArchiveDelivery()
        restoreAutoDownloadSettingIfSaved()
        remotePhase = .idle
        activeAttemptID = nil
        didCommitInstall = false
        didStartRelaunchHandoff = false
        didCancelRemote = false
        allowSparkleRelaunch = false
        needsCancelStagedInstaller = false
        installStartedAt = nil
        downloadStartedAt = nil
        preDownloadPersistentTokens = nil
        didVerifySparkleDownload = false
        expectedEdSignatureBase64 = nil
        expectedArchiveSHA256 = nil
        deferredHandoffFailureReason = nil
        userDriver?.endRemoteSession()
    }
}
