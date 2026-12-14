import CoreProtocol
import Foundation
import Sparkle

extension SparkleHostUpdateController {
    func handleProbedUpdateFound(candidate: SparkleUpdateCandidate) {
        guard remotePhase == .probingCheck, !didCancelRemote else {
            return
        }
        guard !candidate.isInformationOnly,
              !candidate.isMajorUpgrade,
              candidate.installationType.lowercased() == "application",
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
        guard !didCancelRemote, candidate == expected else {
            needsCancelStagedInstaller = true
            return false
        }
        guard verifyDualSignature(for: expected) else {
            needsCancelStagedInstaller = true
            didEmitTerminalRemoteEvent = true
            onRemoteEvent?(.failed(.signatureInvalid))
            return false
        }
        onRemoteEvent?(.readyToInstall(expected))
        onRemoteEvent?(.installing(expected))
        pendingImmediateInstall = SendableRelaunchBox(installHandler)
        relaunchPrepTask?.cancel()
        relaunchPrepTask = Task { @MainActor [weak self] in
            guard let self else {
                return
            }
            let allowed = await self.onBeforeRelaunch?(expected) ?? false
            guard let boxedHandler = self.pendingImmediateInstall else {
                return
            }
            self.pendingImmediateInstall = nil
            self.restoreAutoDownloadSettingIfSaved()
            if !Task.isCancelled, !self.didCancelRemote, allowed {
                self.allowSparkleRelaunch = true
                self.didStartRelaunchHandoff = true
                boxedHandler.invoke()
            } else {
                self.allowSparkleRelaunch = false
                self.needsCancelStagedInstaller = true
                boxedHandler.invoke()
            }
        }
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
            let reason = error.map(SparkleErrorClassifier.failureReason(for:)) ?? .installFailed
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
            guard let self, !self.didCancelRemote, !self.didEmitTerminalRemoteEvent else {
                return
            }
            self.didEmitTerminalRemoteEvent = true
            self.onRemoteEvent?(.failed(.requiresAdminAuth))
        }
        driver.onUnexpectedRemoteStageFailure = { [weak self] reason in
            guard let self, !self.didCancelRemote, !self.didEmitTerminalRemoteEvent else {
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
        relaunchPrepTask?.cancel()
        relaunchPrepTask = nil
        pendingImmediateInstall = nil
        restoreAutoDownloadSettingIfSaved()
        remotePhase = .idle
        didStartRelaunchHandoff = false
        didCancelRemote = false
        allowSparkleRelaunch = false
        needsCancelStagedInstaller = false
        installStartedAt = nil
        expectedEdSignatureBase64 = nil
        userDriver?.endRemoteSession()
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
        case .idle:
            false
        case .probingCheck:
            updateCheck == .updateInformation
        case .awaitingInstallApproval:
            false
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
        if didCancelRemote {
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
        guard candidate == expected,
              !item.isInformationOnlyUpdate,
              !item.isMajorUpgrade,
              item.installationType.lowercased() == "application",
              SystemHostUpdateSignatureVerifier.isValidBase64Ed25519Signature(
                  SparkleUpdateCandidate(item: item).edSignatureBase64
              )
        else {
            throw NSError(
                domain: SUSparkleErrorDomain,
                code: Int(SUError.validationError.rawValue),
                userInfo: [NSLocalizedDescriptionKey: "Appcast item no longer matches expected release."]
            )
        }
    }

    func updater(_: SPUUpdater, willDownloadUpdate _: SUAppcastItem, with _: NSMutableURLRequest) {
        if case .silentInstalling = remotePhase, !didCancelRemote {
            onRemoteEvent?(.downloading(progressPercent: 0))
        }
    }

    func updater(_: SPUUpdater, didDownloadUpdate item: SUAppcastItem) {
        if case .silentInstalling = remotePhase, !didCancelRemote {
            if let downloadedSignature = SparkleUpdateCandidate(item: item).edSignatureBase64 {
                expectedEdSignatureBase64 = downloadedSignature
            }
            onRemoteEvent?(.downloading(progressPercent: 100))
        }
    }

    func updater(_: SPUUpdater, willExtractUpdate _: SUAppcastItem) {
        if case .silentInstalling = remotePhase, !didCancelRemote {
            onRemoteEvent?(.extracting(progressPercent: 0))
        }
    }

    func updater(_: SPUUpdater, didExtractUpdate _: SUAppcastItem) {
        if case .silentInstalling = remotePhase, !didCancelRemote {
            onRemoteEvent?(.extracting(progressPercent: 100))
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
            needsCancelStagedInstaller = true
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
