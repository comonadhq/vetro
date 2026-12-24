import CoreProtocol
import Foundation
import Sparkle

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
        case .idle, .awaitingInstallApproval, .preflightVerifying, .relaunching:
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
        if didCancelRemote || !didCommitInstall {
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
              !item.isDeltaUpdate,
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

    func updater(_: SPUUpdater, willDownloadUpdate _: SUAppcastItem, with request: NSMutableURLRequest) {
        handleWillDownloadUpdate(request: request)
    }

    func updater(_: SPUUpdater, didDownloadUpdate item: SUAppcastItem) {
        _ = handleDownloadedUpdate(isDeltaUpdate: item.isDeltaUpdate)
    }

    func updater(_: SPUUpdater, willExtractUpdate _: SUAppcastItem) {
        handleWillExtractUpdate()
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

    func updaterWillRelaunchApplication(_: SPUUpdater) {
        isRelaunchingForUpdate = true
    }

    func updater(_: SPUUpdater, didFinishUpdateCycleFor updateCheck: SPUUpdateCheck, error: (any Error)?) {
        isRelaunchingForUpdate = false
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
