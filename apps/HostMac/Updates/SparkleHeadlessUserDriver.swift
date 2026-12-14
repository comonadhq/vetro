import CoreProtocol
import Foundation
import Sparkle

struct SparkleUpdateCandidate: Equatable, Sendable {
    let displayVersion: String
    let buildVersion: String
    let releaseNotesHTML: String?
    let installationType: String
    let isInformationOnly: Bool
    let isMajorUpgrade: Bool
    let isDeltaUpdate: Bool
    let edSignatureBase64: String?
    let fileURL: URL?

    init(
        displayVersion: String,
        buildVersion: String,
        releaseNotesHTML: String?,
        installationType: String,
        isInformationOnly: Bool,
        isMajorUpgrade: Bool = false,
        isDeltaUpdate: Bool = false,
        edSignatureBase64: String? = nil,
        fileURL: URL? = nil
    ) {
        self.displayVersion = displayVersion
        self.buildVersion = buildVersion
        self.releaseNotesHTML = releaseNotesHTML
        self.installationType = installationType
        self.isInformationOnly = isInformationOnly
        self.isMajorUpgrade = isMajorUpgrade
        self.isDeltaUpdate = isDeltaUpdate
        self.edSignatureBase64 = edSignatureBase64
        self.fileURL = fileURL
    }

    init(item: SUAppcastItem) {
        let enclosure = item.propertiesDictionary["enclosure"] as? [AnyHashable: Any]
        let edSignature = enclosure?["sparkle:edSignature"] as? String
        self.init(
            displayVersion: item.displayVersionString,
            buildVersion: item.versionString,
            releaseNotesHTML: item.itemDescription,
            installationType: item.installationType,
            isInformationOnly: item.isInformationOnlyUpdate,
            isMajorUpgrade: item.isMajorUpgrade,
            isDeltaUpdate: item.isDeltaUpdate,
            edSignatureBase64: edSignature,
            fileURL: item.fileURL
        )
    }
}

@MainActor
final class DualModeSparkleUserDriver: NSObject {
    enum Mode: Equatable {
        case local
        case remote
    }

    enum RemotePurpose: Equatable {
        case none
        case probing
        case silentInstall
        case cancellingInstaller
    }

    private static let skippedVersionDefaultsKeys = [
        "SUSkippedVersion",
        "SUSkippedMajorVersion",
        "SUSkippedMajorSubreleaseVersion"
    ]

    private let standardDriver: SPUStandardUserDriver
    private let userDefaults: UserDefaults?

    var onSilentInstallAuthRequired: (@MainActor () -> Void)?
    var onUnexpectedRemoteStageFailure: (@MainActor (HostUpdateFailureReason) -> Void)?

    private(set) var mode: Mode = .local
    private(set) var remotePurpose: RemotePurpose = .none
    private var didSaveSkippedPreferences = false
    private var savedSkippedPreferences: [String: Any] = [:]

    var isRemoteActive: Bool {
        mode == .remote
    }

    init(hostBundle: Bundle = .main, userDefaults: UserDefaults? = .standard) {
        standardDriver = SPUStandardUserDriver(hostBundle: hostBundle, delegate: nil)
        self.userDefaults = userDefaults
        super.init()
    }

    func beginRemoteSession(_ purpose: RemotePurpose) {
        if purpose == .silentInstall || purpose == .cancellingInstaller {
            preserveSkippedPreferencesIfNeeded()
        }
        mode = .remote
        remotePurpose = purpose
    }

    func beginLocalSession() {
        guard mode != .remote else {
            return
        }
        mode = .local
        remotePurpose = .none
    }

    func endRemoteSession() {
        restoreSkippedPreferencesIfNeeded()
        mode = .local
        remotePurpose = .none
    }

    func handleRemoteUpdateFound(
        stage: SPUUserUpdateStage,
        reply: @escaping (SPUUserUpdateChoice) -> Void
    ) {
        switch stage {
        case .downloaded:
            preserveSkippedPreferencesIfNeeded()
            reply(.skip)
            if remotePurpose == .silentInstall {
                onSilentInstallAuthRequired?()
            }
        case .installing:
            preserveSkippedPreferencesIfNeeded()
            reply(.skip)
            if remotePurpose == .silentInstall {
                onUnexpectedRemoteStageFailure?(.busy)
            }
        case .notDownloaded:
            reply(.dismiss)
            if remotePurpose == .silentInstall {
                onUnexpectedRemoteStageFailure?(.installFailed)
            }
        @unknown default:
            reply(.dismiss)
            if remotePurpose == .silentInstall {
                onUnexpectedRemoteStageFailure?(.installFailed)
            }
        }
    }

    private func preserveSkippedPreferencesIfNeeded() {
        guard !didSaveSkippedPreferences else {
            return
        }
        didSaveSkippedPreferences = true
        var snapshot: [String: Any] = [:]
        for key in Self.skippedVersionDefaultsKeys {
            if let existing = userDefaults?.object(forKey: key) {
                snapshot[key] = existing
            }
        }
        savedSkippedPreferences = snapshot
    }

    func restoreSkippedPreferencesIfNeeded() {
        guard didSaveSkippedPreferences else {
            return
        }
        didSaveSkippedPreferences = false
        let previous = savedSkippedPreferences
        savedSkippedPreferences = [:]
        for key in Self.skippedVersionDefaultsKeys {
            if let value = previous[key] {
                userDefaults?.set(value, forKey: key)
            } else {
                userDefaults?.removeObject(forKey: key)
            }
        }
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
            if remotePurpose != .cancellingInstaller {
                cancellation()
            }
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
        handleRemoteUpdateFound(stage: state.stage, reply: reply)
    }

    func showUpdateReleaseNotes(with downloadData: SPUDownloadData) {
        if mode == .local {
            standardDriver.showUpdateReleaseNotes(with: downloadData)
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
        acknowledgement()
    }

    func showUpdaterError(_ error: any Error, acknowledgement: @escaping () -> Void) {
        guard mode == .remote else {
            standardDriver.showUpdaterError(error, acknowledgement: acknowledgement)
            return
        }
        acknowledgement()
    }

    func showDownloadInitiated(cancellation: @escaping () -> Void) {
        guard mode == .remote else {
            standardDriver.showDownloadInitiated(cancellation: cancellation)
            return
        }
        cancellation()
    }

    func showDownloadDidReceiveExpectedContentLength(_ expectedContentLength: UInt64) {
        if mode == .local {
            standardDriver.showDownloadDidReceiveExpectedContentLength(expectedContentLength)
        }
    }

    func showDownloadDidReceiveData(ofLength length: UInt64) {
        if mode == .local {
            standardDriver.showDownloadDidReceiveData(ofLength: length)
        }
    }

    func showDownloadDidStartExtractingUpdate() {
        if mode == .local {
            standardDriver.showDownloadDidStartExtractingUpdate()
        }
    }

    func showExtractionReceivedProgress(_ progress: Double) {
        if mode == .local {
            standardDriver.showExtractionReceivedProgress(progress)
        }
    }

    func showReady(toInstallAndRelaunch reply: @escaping (SPUUserUpdateChoice) -> Void) {
        guard mode == .remote else {
            standardDriver.showReady(toInstallAndRelaunch: reply)
            return
        }
        preserveSkippedPreferencesIfNeeded()
        reply(.skip)
    }

    func showInstallingUpdate(
        withApplicationTerminated applicationTerminated: Bool,
        retryTerminatingApplication: @escaping () -> Void
    ) {
        if mode == .local {
            standardDriver.showInstallingUpdate(
                withApplicationTerminated: applicationTerminated,
                retryTerminatingApplication: retryTerminatingApplication
            )
        }
    }

    func showUpdateInstalledAndRelaunched(_ relaunched: Bool, acknowledgement: @escaping () -> Void) {
        guard mode == .remote else {
            standardDriver.showUpdateInstalledAndRelaunched(relaunched, acknowledgement: acknowledgement)
            return
        }
        acknowledgement()
    }

    func dismissUpdateInstallation() {
        if mode == .local {
            standardDriver.dismissUpdateInstallation()
        }
    }

    func showUpdateInFocus() {
        if mode == .local {
            standardDriver.showUpdateInFocus()
        }
    }
}
