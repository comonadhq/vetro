import CoreProtocol
import Darwin
import Foundation
import NetworkAdapters
import Sparkle
import Synchronization

struct RemoteUpdateSessionPeer: Sendable {
    let sessionID: UUID
    let host: HostSessionArbiter
    let deviceName: String
    let peerKeyFingerprint: String
}

@MainActor
struct HostRemoteUpdateState {
    let driver: any HostRemoteUpdateDriving
    let relaunchResumeStore: HostUpdateRelaunchResumeStore
    let authorityGate = HostUpdateAuthorityGate()
    var attemptID: UUID?
    var activePeer: RemoteUpdateSessionPeer?
    var stagedCandidate: HostUpdateVersionInfo?
    var stagedAvailableInfo: HostUpdateAvailableInfo?
    var auditedAvailableCandidate: HostUpdateVersionInfo?
    var isCheckingOrInstalling = false
    var hasInstallRequest = false
    var committedRelaunchPeer: RemoteUpdateSessionPeer?
    var committedRelaunchTarget: HostUpdateVersionInfo?
    var committedRelaunchResume: PendingHostUpdateRelaunchResume?
    var eventSendTask: Task<Void, Never>?
    var sendGeneration: UInt64 = 0

    var isRelaunchCommitted: Bool {
        authorityGate.isRelaunchCommitted
    }

    init(
        driver: (any HostRemoteUpdateDriving)? = nil,
        relaunchResumeDefaults: UserDefaults? = nil
    ) {
        self.driver = driver ?? InertHostRemoteUpdateDriver()
        relaunchResumeStore = HostUpdateRelaunchResumeStore(defaults: relaunchResumeDefaults)
    }

    mutating func resetFlowState() {
        attemptID = nil
        activePeer = nil
        stagedCandidate = nil
        stagedAvailableInfo = nil
        auditedAvailableCandidate = nil
        isCheckingOrInstalling = false
        hasInstallRequest = false
        sendGeneration &+= 1
        authorityGate.clearAttempt()
    }
}

enum HostRemoteUpdateEvent: Equatable, Sendable {
    case checking
    case upToDate
    case available(HostUpdateAvailableInfo)
    case downloading(progressPercent: UInt8)
    case extracting(progressPercent: UInt8)
    case readyToInstall(HostUpdateVersionInfo)
    case installing(HostUpdateVersionInfo)
    case unavailable(HostUpdateFailureReason)
    case failed(HostUpdateFailureReason)
}

@MainActor
protocol HostRemoteUpdateDriving: AnyObject {
    var currentVersion: HostReleaseVersion { get }
    var availability: HostUpdateAvailability { get }
    var entitlementMode: EntitlementMode { get }
    var isBusyWithLocalUpdate: Bool { get }
    var onRemoteEvent: (@MainActor (HostRemoteUpdateEvent) -> Void)? { get set }
    var onBeforeRelaunch: (@MainActor (UUID, HostUpdateVersionInfo) async -> Bool)? { get set }
    var onFinishRelaunchTeardown: (@MainActor (HostUpdateVersionInfo) async -> Void)? { get set }
    var onCommittedPreparationFailed: (@MainActor (HostUpdateFailureReason) async -> Void)? { get set }
    var onRelaunchHandoffFailed: (@MainActor (HostUpdateFailureReason) async -> Void)? { get set }

    func startRemoteCheck() -> HostUpdateFailureReason?
    func startRemoteInstall(expected: HostUpdateVersionInfo, attemptID: UUID) -> HostUpdateFailureReason?
    @discardableResult
    func cancelRemoteUpdate() -> Bool
}

extension HostRemoteUpdateDriving {
    func startRemoteInstall(expected: HostUpdateVersionInfo) -> HostUpdateFailureReason? {
        startRemoteInstall(expected: expected, attemptID: UUID())
    }
}

@MainActor
final class InertHostRemoteUpdateDriver: HostRemoteUpdateDriving {
    let currentVersion: HostReleaseVersion
    let availability: HostUpdateAvailability
    let entitlementMode: EntitlementMode
    var isBusyWithLocalUpdate = false
    var onRemoteEvent: (@MainActor (HostRemoteUpdateEvent) -> Void)?
    var onBeforeRelaunch: (@MainActor (UUID, HostUpdateVersionInfo) async -> Bool)?
    var onFinishRelaunchTeardown: (@MainActor (HostUpdateVersionInfo) async -> Void)?
    var onCommittedPreparationFailed: (@MainActor (HostUpdateFailureReason) async -> Void)?
    var onRelaunchHandoffFailed: (@MainActor (HostUpdateFailureReason) async -> Void)?

    init(
        currentVersion: HostReleaseVersion = HostReleaseVersion.from(infoDictionary: Bundle.main.infoDictionary),
        availability: HostUpdateAvailability = .disabledForTests,
        entitlementMode: EntitlementMode = .buildDefault
    ) {
        self.currentVersion = currentVersion
        self.availability = availability
        self.entitlementMode = entitlementMode
    }

    func startRemoteCheck() -> HostUpdateFailureReason? {
        HostUpdatePolicy.unavailabilityReason(for: availability, entitlementMode: entitlementMode) ?? .unconfigured
    }

    func startRemoteInstall(expected _: HostUpdateVersionInfo, attemptID _: UUID) -> HostUpdateFailureReason? {
        HostUpdatePolicy.unavailabilityReason(for: availability, entitlementMode: entitlementMode) ?? .unconfigured
    }

    @discardableResult
    func cancelRemoteUpdate() -> Bool {
        false
    }
}

final class HostUpdateAuthorityGate: Sendable {
    private struct State {
        var sessionID: UUID?
        var attemptID: UUID?
        var isRelaunchCommitted = false
    }

    private let state = Mutex(State())

    var isRelaunchCommitted: Bool {
        state.withLock { $0.isRelaunchCommitted }
    }

    func arm(sessionID: UUID) {
        state.withLock { current in
            guard !current.isRelaunchCommitted else {
                return
            }
            if current.sessionID != sessionID {
                current.attemptID = nil
            }
            current.sessionID = sessionID
        }
    }

    func armAttempt(_ attemptID: UUID, for sessionID: UUID) {
        state.withLock { current in
            guard !current.isRelaunchCommitted, current.sessionID == sessionID else {
                return
            }
            current.attemptID = attemptID
        }
    }

    func clearAttempt() {
        state.withLock { current in
            guard !current.isRelaunchCommitted else {
                return
            }
            current.attemptID = nil
        }
    }

    func tryCancelAttempt(forSession sessionID: UUID) -> Bool {
        state.withLock { current in
            guard !current.isRelaunchCommitted else {
                return false
            }
            if current.sessionID == sessionID {
                current.attemptID = nil
            }
            return true
        }
    }

    func tryDisarm(ifMatching sessionID: UUID? = nil) -> Bool {
        state.withLock { current in
            guard !current.isRelaunchCommitted else {
                return false
            }
            if sessionID == nil || current.sessionID == sessionID {
                current.sessionID = nil
                current.attemptID = nil
            }
            return true
        }
    }

    func disarm(ifMatching sessionID: UUID? = nil) {
        _ = tryDisarm(ifMatching: sessionID)
    }

    func isArmed(for sessionID: UUID) -> Bool {
        state.withLock { $0.sessionID == sessionID }
    }

    func runIfArmed<T>(for sessionID: UUID, _ body: () -> T) -> T? {
        state.withLock { current in
            guard current.sessionID == sessionID else {
                return nil
            }
            return body()
        }
    }

    func isAttemptAuthorized(
        sessionID: UUID,
        attemptID: UUID,
        isAccessible: () -> Bool
    ) -> Bool? {
        state.withLock { current in
            guard !current.isRelaunchCommitted,
                  current.sessionID == sessionID,
                  current.attemptID == attemptID
            else {
                return nil
            }
            guard isAccessible() else {
                current.sessionID = nil
                current.attemptID = nil
                return nil
            }
            return true
        }
    }

    func commitRelaunchIfArmed(
        sessionID: UUID,
        attemptID: UUID,
        isAccessible: () -> Bool
    ) -> Bool? {
        state.withLock { current in
            guard !current.isRelaunchCommitted,
                  current.sessionID == sessionID,
                  current.attemptID == attemptID
            else {
                return nil
            }
            guard isAccessible() else {
                current.sessionID = nil
                current.attemptID = nil
                return nil
            }
            current.isRelaunchCommitted = true
            return true
        }
    }

    func clearRelaunchCommitted() {
        state.withLock { current in
            current.sessionID = nil
            current.attemptID = nil
            current.isRelaunchCommitted = false
        }
    }
}

protocol HostUpdateInstallAuthorizationChecking: Sendable {
    func requiresAdminAuthorization(bundlePath: String, installationType: String) -> Bool
}

struct SystemHostUpdateAuthChecker: HostUpdateInstallAuthorizationChecking {
    private let canMatchOwnerAndGroup: @Sendable (uid_t, gid_t) -> Bool

    init(
        canMatchOwnerAndGroup: @escaping @Sendable (uid_t, gid_t) -> Bool =
            SystemHostUpdateAuthChecker.defaultCanMatchOwnerAndGroup
    ) {
        self.canMatchOwnerAndGroup = canMatchOwnerAndGroup
    }

    func requiresAdminAuthorization(bundlePath: String, installationType: String) -> Bool {
        if installationType.lowercased() == "package" {
            return true
        }
        let effectiveUID = geteuid()
        if effectiveUID == 0 {
            return false
        }
        let fileManager = FileManager.default
        let parentPath = URL(fileURLWithPath: bundlePath).deletingLastPathComponent().path
        guard fileManager.isWritableFile(atPath: bundlePath),
              fileManager.isWritableFile(atPath: parentPath)
        else {
            return true
        }
        var bundleStat = stat()
        guard lstat(bundlePath, &bundleStat) == 0 else {
            return true
        }
        if bundleStat.st_uid != effectiveUID {
            return true
        }
        return !canMatchOwnerAndGroup(bundleStat.st_uid, bundleStat.st_gid)
    }

    static func defaultCanMatchOwnerAndGroup(uid: uid_t, gid: gid_t) -> Bool {
        let fileManager = FileManager.default
        let tempDir = fileManager.temporaryDirectory
            .appendingPathComponent("vetro-update-auth-\(UUID().uuidString)", isDirectory: true)
        do {
            try fileManager.createDirectory(at: tempDir, withIntermediateDirectories: true)
        } catch {
            return false
        }
        defer { try? fileManager.removeItem(at: tempDir) }
        let probeFile = tempDir.appendingPathComponent("permission_test", isDirectory: false)
        guard fileManager.createFile(atPath: probeFile.path, contents: Data()) else {
            return false
        }
        return Darwin.chown(probeFile.path, uid, gid) == 0
    }
}

enum HostRemoteUpdateReleaseNotes {
    private static let htmlTagRegex: NSRegularExpression? = try? NSRegularExpression(pattern: "<[^>]+>")
    private static let whitespaceRegex: NSRegularExpression? = try? NSRegularExpression(pattern: "\\s+")

    static func sanitize(_ raw: String) -> String {
        var text = raw
        if let htmlTagRegex {
            let range = NSRange(text.startIndex ..< text.endIndex, in: text)
            text = htmlTagRegex.stringByReplacingMatches(in: text, range: range, withTemplate: " ")
        }
        text = decodeBasicEntities(text)
        if let whitespaceRegex {
            let range = NSRange(text.startIndex ..< text.endIndex, in: text)
            text = whitespaceRegex.stringByReplacingMatches(in: text, range: range, withTemplate: " ")
        }
        text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return truncateUTF8(text, maxBytes: HostUpdateWireLimits.maxReleaseNotesBytes)
    }

    private static func decodeBasicEntities(_ input: String) -> String {
        input
            .replacingOccurrences(of: "&nbsp;", with: " ")
            .replacingOccurrences(of: "&amp;", with: "&")
            .replacingOccurrences(of: "&lt;", with: "<")
            .replacingOccurrences(of: "&gt;", with: ">")
            .replacingOccurrences(of: "&quot;", with: "\"")
            .replacingOccurrences(of: "&#39;", with: "'")
            .replacingOccurrences(of: "&apos;", with: "'")
    }

    private static func truncateUTF8(_ text: String, maxBytes: Int) -> String {
        guard text.utf8.count > maxBytes else {
            return text
        }
        var result = ""
        result.reserveCapacity(maxBytes)
        var usedBytes = 0
        for scalar in text.unicodeScalars {
            let scalarBytes = scalar.utf8.count
            if usedBytes + scalarBytes > maxBytes {
                break
            }
            result.unicodeScalars.append(scalar)
            usedBytes += scalarBytes
        }
        return result.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

enum SparkleErrorClassifier {
    static func failureReason(for error: NSError) -> HostUpdateFailureReason {
        specificFailureReason(for: error, remainingDepth: 8) ?? .installFailed
    }

    private static func specificFailureReason(for error: NSError, remainingDepth: Int) -> HostUpdateFailureReason? {
        if remainingDepth <= 0 {
            return nil
        }
        if error.domain == NSURLErrorDomain {
            return .networkError
        }
        if error.domain == NSCocoaErrorDomain, error.code == NSFileWriteNoPermissionError {
            return .requiresAdminAuth
        }
        if error.domain == SUSparkleErrorDomain,
           let code = SUError(rawValue: OSStatus(error.code)) {
            if let direct = nonWrapperReason(for: code) {
                return direct
            }
            if let nested = nestedSpecificReason(in: error, remainingDepth: remainingDepth - 1) {
                return nested
            }
            return wrapperFallbackReason(for: code)
        }
        return nestedSpecificReason(in: error, remainingDepth: remainingDepth - 1)
    }

    private static func nestedSpecificReason(in error: NSError, remainingDepth: Int) -> HostUpdateFailureReason? {
        if let underlying = error.userInfo[NSUnderlyingErrorKey] as? NSError,
           let reason = specificFailureReason(for: underlying, remainingDepth: remainingDepth) {
            return reason
        }
        if let multiple = error.userInfo[NSMultipleUnderlyingErrorsKey] as? [NSError] {
            for candidate in multiple {
                if let reason = specificFailureReason(for: candidate, remainingDepth: remainingDepth) {
                    return reason
                }
            }
        }
        return nil
    }

    private static func nonWrapperReason(for code: SUError) -> HostUpdateFailureReason? {
        switch code {
        case .authenticationFailure, .installationAuthorizeLaterError, .installationWriteNoPermissionError:
            .requiresAdminAuth
        case .signatureError, .validationError, .insufficientSigningError, .noPublicDSAFoundError:
            .signatureInvalid
        case .insecureFeedURLError, .invalidFeedURLError, .invalidUpdaterError,
             .invalidHostBundleIdentifierError, .invalidHostVersionError:
            .unconfigured
        case .installationCanceledError:
            .cancelled
        case .appcastError, .appcastParseError, .downloadError, .resumeAppcastError,
             .noUpdateError, .runningFromDiskImageError, .runningTranslocated,
             .webKitTerminationError, .releaseNotesError, .temporaryDirectoryError,
             .unarchivingError, .fileCopyFailure, .missingUpdateError,
             .missingInstallerToolError, .relaunchError, .installationError,
             .downgradeError, .notValidUpdateError, .agentInvalidationError,
             .incorrectAPIUsageError:
            nil
        @unknown default:
            nil
        }
    }

    private static func wrapperFallbackReason(for code: SUError) -> HostUpdateFailureReason? {
        switch code {
        case .appcastError, .appcastParseError, .downloadError, .resumeAppcastError:
            .networkError
        default:
            nil
        }
    }

    static func isUpToDateNoUpdateError(_ error: NSError) -> Bool {
        guard let rawReason = error.userInfo[SPUNoUpdateFoundReasonKey] as? Int,
              let reason = SPUNoUpdateFoundReason(rawValue: OSStatus(rawReason))
        else {
            return true
        }
        switch reason {
        case .unknown, .onLatestVersion, .onNewerThanLatestVersion:
            return true
        case .systemIsTooOld, .systemIsTooNew, .hardwareDoesNotSupportARM64:
            return false
        @unknown default:
            return true
        }
    }
}
