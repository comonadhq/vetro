import Foundation

public enum HostUpdateWireLimits {
    public static let maxVersionBytes = 64
    public static let maxBuildBytes = 64
    public static let maxReleaseNotesBytes = 4096
    public static let maxProgressPercent: UInt8 = 100
}

public struct HostUpdateVersionInfo: Equatable, Hashable, Sendable {
    public let version: String
    public let build: String

    public init(version: String, build: String) throws(ProtocolError) {
        guard !version.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              version.utf8.count <= HostUpdateWireLimits.maxVersionBytes
        else {
            throw .valueOutOfRange(
                "host update version must be 1...\(HostUpdateWireLimits.maxVersionBytes) non-blank UTF-8 bytes"
            )
        }
        guard !build.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              build.utf8.count <= HostUpdateWireLimits.maxBuildBytes
        else {
            throw .valueOutOfRange(
                "host update build must be 1...\(HostUpdateWireLimits.maxBuildBytes) non-blank UTF-8 bytes"
            )
        }
        self.version = version
        self.build = build
    }

    public var displayString: String {
        "v\(version) (\(build))"
    }
}

public struct HostUpdateAvailableInfo: Equatable, Sendable {
    public let available: HostUpdateVersionInfo
    public let releaseNotesSummary: String

    public init(available: HostUpdateVersionInfo, releaseNotesSummary: String = "") throws(ProtocolError) {
        guard releaseNotesSummary.utf8.count <= HostUpdateWireLimits.maxReleaseNotesBytes else {
            throw .valueOutOfRange(
                "host update release notes exceed \(HostUpdateWireLimits.maxReleaseNotesBytes) UTF-8 bytes"
            )
        }
        self.available = available
        self.releaseNotesSummary = releaseNotesSummary
    }
}

public enum HostUpdateFailureReason: UInt8, CaseIterable, Equatable, Sendable {
    case requiresAdminAuth = 1
    case unconfigured = 2
    case selfBuilt = 3
    case signatureInvalid = 4
    case networkError = 5
    case busy = 6
    case viewOnlyDenied = 7
    case versionMismatch = 8
    case cancelled = 9
    case installFailed = 10

    public var auditLabel: String {
        switch self {
        case .requiresAdminAuth: "requires_admin_auth"
        case .unconfigured: "unconfigured"
        case .selfBuilt: "self_built"
        case .signatureInvalid: "signature_invalid"
        case .networkError: "network_error"
        case .busy: "busy"
        case .viewOnlyDenied: "view_only_denied"
        case .versionMismatch: "version_mismatch"
        case .cancelled: "cancelled"
        case .installFailed: "install_failed"
        }
    }
}

public enum HostUpdateState: Equatable, Sendable {
    case idle
    case checking
    case upToDate
    case available(HostUpdateAvailableInfo)
    case downloading(progressPercent: UInt8)
    case extracting(progressPercent: UInt8)
    case readyToInstall(HostUpdateVersionInfo)
    case installing(HostUpdateVersionInfo)
    case relaunching(HostUpdateVersionInfo)
    case unavailable(HostUpdateFailureReason)
    case failed(HostUpdateFailureReason)
}

public struct HostUpdateStatusPayload: Equatable, Sendable {
    public let current: HostUpdateVersionInfo
    public let state: HostUpdateState

    public init(current: HostUpdateVersionInfo, state: HostUpdateState) throws(ProtocolError) {
        switch state {
        case let .downloading(progressPercent), let .extracting(progressPercent):
            guard progressPercent <= HostUpdateWireLimits.maxProgressPercent else {
                throw .valueOutOfRange(
                    "host update progress \(progressPercent) exceeds \(HostUpdateWireLimits.maxProgressPercent)"
                )
            }
        case .idle, .checking, .upToDate, .available, .readyToInstall,
             .installing, .relaunching, .unavailable, .failed:
            break
        }
        self.current = current
        self.state = state
    }
}
