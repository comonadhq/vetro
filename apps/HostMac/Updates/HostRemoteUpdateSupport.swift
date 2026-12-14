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
    let authorityGate = HostUpdateAuthorityGate()
    var activePeer: RemoteUpdateSessionPeer?
    var stagedCandidate: HostUpdateVersionInfo?
    var auditedAvailableCandidate: HostUpdateVersionInfo?
    var isCheckingOrInstalling = false
    var hasInstallRequest = false
    var isRelaunchCommitted = false
    var eventSendTask: Task<Void, Never>?

    init(driver: (any HostRemoteUpdateDriving)? = nil) {
        self.driver = driver ?? InertHostRemoteUpdateDriver()
    }

    mutating func resetFlowState() {
        activePeer = nil
        stagedCandidate = nil
        auditedAvailableCandidate = nil
        isCheckingOrInstalling = false
        hasInstallRequest = false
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
    case preparingRelaunch(HostUpdateVersionInfo)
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
    var onBeforeRelaunch: (@MainActor (HostUpdateVersionInfo) async -> Bool)? { get set }

    func startRemoteCheck() -> HostUpdateFailureReason?
    func startRemoteInstall(expected: HostUpdateVersionInfo) -> HostUpdateFailureReason?
    @discardableResult
    func cancelRemoteUpdate() -> Bool
}

@MainActor
final class InertHostRemoteUpdateDriver: HostRemoteUpdateDriving {
    let currentVersion: HostReleaseVersion
    let availability: HostUpdateAvailability
    let entitlementMode: EntitlementMode
    var isBusyWithLocalUpdate = false
    var onRemoteEvent: (@MainActor (HostRemoteUpdateEvent) -> Void)?
    var onBeforeRelaunch: (@MainActor (HostUpdateVersionInfo) async -> Bool)?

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

    func startRemoteInstall(expected _: HostUpdateVersionInfo) -> HostUpdateFailureReason? {
        HostUpdatePolicy.unavailabilityReason(for: availability, entitlementMode: entitlementMode) ?? .unconfigured
    }

    @discardableResult
    func cancelRemoteUpdate() -> Bool {
        false
    }
}

final class HostUpdateAuthorityGate: Sendable {
    private let armedSessionID = Mutex<UUID?>(nil)

    func arm(sessionID: UUID) {
        armedSessionID.withLock { $0 = sessionID }
    }

    func disarm(ifMatching sessionID: UUID? = nil) {
        armedSessionID.withLock { current in
            if sessionID == nil || current == sessionID {
                current = nil
            }
        }
    }

    func isArmed(for sessionID: UUID) -> Bool {
        armedSessionID.withLock { $0 == sessionID }
    }

    func runIfArmed<T>(for sessionID: UUID, _ body: () -> T) -> T? {
        armedSessionID.withLock { current in
            guard current == sessionID else {
                return nil
            }
            return body()
        }
    }
}

protocol HostUpdateInstallAuthorizationChecking: Sendable {
    func requiresAdminAuthorization(bundlePath: String, installationType: String) -> Bool
}

struct SystemHostUpdateAuthChecker: HostUpdateInstallAuthorizationChecking {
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
        return false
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
        if error.domain == NSURLErrorDomain {
            return .networkError
        }
        guard error.domain == SUSparkleErrorDomain,
              let code = SUError(rawValue: OSStatus(error.code))
        else {
            if let underlying = error.userInfo[NSUnderlyingErrorKey] as? NSError {
                return failureReason(for: underlying)
            }
            return .installFailed
        }
        switch code {
        case .authenticationFailure, .installationAuthorizeLaterError, .installationWriteNoPermissionError:
            return .requiresAdminAuth
        case .signatureError, .validationError, .insufficientSigningError, .noPublicDSAFoundError:
            return .signatureInvalid
        case .insecureFeedURLError, .invalidFeedURLError, .invalidUpdaterError,
             .invalidHostBundleIdentifierError, .invalidHostVersionError:
            return .unconfigured
        case .installationCanceledError:
            return .cancelled
        case .appcastError, .appcastParseError, .downloadError, .resumeAppcastError:
            return .networkError
        case .noUpdateError, .runningFromDiskImageError, .runningTranslocated,
             .webKitTerminationError, .releaseNotesError, .temporaryDirectoryError,
             .unarchivingError, .fileCopyFailure, .missingUpdateError,
             .missingInstallerToolError, .relaunchError, .installationError,
             .downgradeError, .notValidUpdateError, .agentInvalidationError,
             .incorrectAPIUsageError:
            return .installFailed
        @unknown default:
            return .installFailed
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
