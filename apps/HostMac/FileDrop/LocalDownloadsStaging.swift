import CoreProtocol
import CoreServices
import Darwin
import Foundation
import Synchronization

final class CommitAuthorityGate: Sendable {
    private struct GateState {
        var revoked = false
        var liveAuthorizationDenied = false
        var refusal = FileTransferFailure.viewOnly
    }

    private let state = Mutex(GateState())
    private let linkLock = Mutex<(token: UUID, savedName: String)?>(nil)
    private let isLiveAuthorized: @Sendable () -> Bool

    init(isLiveAuthorized: @escaping @Sendable () -> Bool = { true }) {
        self.isLiveAuthorized = isLiveAuthorized
    }

    var isRevoked: Bool {
        !isCurrentlyAuthorized()
    }

    var wasDeniedByLiveAuthorization: Bool {
        state.withLock { $0.liveAuthorizationDenied }
    }

    var refusal: FileTransferFailure {
        state.withLock { $0.refusal }
    }

    func isCurrentlyAuthorized() -> Bool {
        if state.withLock({ $0.revoked }) {
            return false
        }
        guard isLiveAuthorized() else {
            state.withLock {
                $0.revoked = true
                $0.liveAuthorizationDenied = true
            }
            return false
        }
        return true
    }

    func markRevokedSynchronously(as refusal: FileTransferFailure = .viewOnly) {
        state.withLock { state in
            if !state.revoked {
                state.revoked = true
                state.refusal = refusal
            }
        }
    }

    func revoke() {
        markRevokedSynchronously()
        linkLock.withLock { _ in }
    }

    func takeCommittedSavedName(for attemptToken: UUID) -> String? {
        linkLock.withLock { current in
            guard let active = current, active.token == attemptToken else {
                return nil
            }
            current = nil
            return active.savedName
        }
    }

    func clearCommittedResult(for attemptToken: UUID) {
        linkLock.withLock { current in
            if current?.token == attemptToken {
                current = nil
            }
        }
    }

    func commitIfAuthorized(
        attemptToken: UUID,
        _ body: () -> DownloadsCommitResult
    ) -> DownloadsCommitResult {
        linkLock.withLock { current in
            if let existing = current, existing.token == attemptToken {
                return .committed(savedName: existing.savedName)
            }
            guard isCurrentlyAuthorized() else {
                return .revoked
            }
            let result = body()
            if case let .committed(savedName) = result {
                current = (attemptToken, savedName)
            }
            return result
        }
    }
}

enum DownloadsStagingError: Error, Equatable, Sendable {
    case stagingDirectoryUnavailable
    case fileOpenFailed(Int32)
    case writeFailed(Int32)
    case notEnoughSpace(missingBytes: UInt64)
}

enum DownloadSpace {
    static func keptFreeBytes(after size: FileByteCount) -> UInt64 {
        size.value > FileByteCount.maximumWithoutLargeFiles ? 5_000_000_000 : 500_000_000
    }

    static func missingBytes(for size: FileByteCount, availableBytes: UInt64) -> UInt64? {
        let needed = size.value + keptFreeBytes(after: size)
        return availableBytes >= needed ? nil : needed - availableBytes
    }
}

enum DownloadsCommitResult: Equatable, Sendable {
    case committed(savedName: String)
    case revoked
    case nameSpaceExhausted
    case storageFailed
}

struct OpenPartNote: @unchecked Sendable {
    static let key = "HostOpenFilePart"

    let defaults: UserDefaults

    var isSet: Bool {
        defaults.bool(forKey: Self.key)
    }

    func set() {
        defaults.set(true, forKey: Self.key)
    }

    func clear() {
        defaults.removeObject(forKey: Self.key)
    }
}

protocol DownloadsStaging: Sendable {
    func openStaging(for offer: FileOffer, sessionID: UUID) async throws(DownloadsStagingError) -> URL
    func append(_ bytes: Data, to staging: URL) async throws(DownloadsStagingError)
    func commitExclusive(
        attemptToken: UUID,
        staging: URL,
        name: TransferBasename,
        authorityGate: CommitAuthorityGate
    ) async -> DownloadsCommitResult
    func discard(staging: URL) async
}

actor LocalDownloadsStaging: DownloadsStaging {
    private static let stagingDirectoryName = ".vetro-staging"
    private static let maxNameAttempts: UInt16 = 999

    private let downloadsDirectory: URL
    private let availableBytes: @Sendable (URL) -> UInt64?
    private let openPart: OpenPartNote?
    private let markAsReceived: @Sendable (URL) -> Bool
    private var openDescriptors: [URL: Int32] = [:]

    init(
        downloadsDirectory: URL? = nil,
        availableBytes: @escaping @Sendable (URL) -> UInt64? = HostDiskSpace.availableBytes(at:),
        openPart: OpenPartNote? = nil,
        markAsReceived: @escaping @Sendable (URL) -> Bool = LocalDownloadsStaging.setQuarantine(on:)
    ) {
        self.availableBytes = availableBytes
        self.openPart = openPart
        self.markAsReceived = markAsReceived
        if let downloadsDirectory {
            self.downloadsDirectory = downloadsDirectory
        } else if let systemDownloads = FileManager.default.urls(
            for: .downloadsDirectory,
            in: .userDomainMask
        ).first {
            self.downloadsDirectory = systemDownloads
        } else {
            self.downloadsDirectory = FileManager.default.homeDirectoryForCurrentUser
                .appendingPathComponent("Downloads", isDirectory: true)
        }
    }

    func removeLeftoversOfACrash() {
        if openPart?.isSet == true, removeLeftovers() {
            openPart?.clear()
        }
    }

    func openStaging(for offer: FileOffer, sessionID: UUID) async throws(DownloadsStagingError) -> URL {
        let stagingDir = try ensurePrivateStagingDirectory()
        _ = removeLeftovers()
        if let available = availableBytes(stagingDir),
           let missing = DownloadSpace.missingBytes(for: offer.size, availableBytes: available) {
            throw .notEnoughSpace(missingBytes: missing)
        }
        let filename = "\(sessionID.uuidString)-\(offer.transferID.rawValue.uuidString).part"
        let stagingURL = stagingDir.appendingPathComponent(filename, isDirectory: false)
        let fd = stagingURL.path.withCString { pathPtr in
            Darwin.open(pathPtr, O_CREAT | O_EXCL | O_EXLOCK | O_NOFOLLOW | O_WRONLY, mode_t(0o600))
        }
        guard fd >= 0 else {
            throw .fileOpenFailed(errno)
        }
        openDescriptors[stagingURL] = fd
        openPart?.set()
        return stagingURL
    }

    func append(_ bytes: Data, to staging: URL) async throws(DownloadsStagingError) {
        guard !bytes.isEmpty else {
            return
        }
        guard let fd = openDescriptors[staging] else {
            throw .writeFailed(EBADF)
        }
        let writeError: Int32? = bytes.withUnsafeBytes { rawBuffer in
            guard let base = rawBuffer.baseAddress else {
                return nil
            }
            var totalWritten = 0
            while totalWritten < rawBuffer.count {
                let remaining = rawBuffer.count - totalWritten
                let result = Darwin.write(fd, base.advanced(by: totalWritten), remaining)
                if result > 0 {
                    totalWritten += result
                } else if result < 0, errno == EINTR {
                    continue
                } else {
                    return errno == 0 ? EIO : errno
                }
            }
            return nil
        }
        if let writeError {
            throw .writeFailed(writeError)
        }
    }

    func commitExclusive(
        attemptToken: UUID,
        staging: URL,
        name: TransferBasename,
        authorityGate: CommitAuthorityGate
    ) async -> DownloadsCommitResult {
        if let fd = openDescriptors.removeValue(forKey: staging) {
            let syncStatus = Darwin.fsync(fd)
            let closeStatus = Darwin.close(fd)
            if syncStatus != 0 || closeStatus != 0 {
                removePart(staging)
                return .storageFailed
            }
        }
        do {
            try FileManager.default.createDirectory(at: downloadsDirectory, withIntermediateDirectories: true)
        } catch {
            removePart(staging)
            return .storageFailed
        }
        guard markAsReceived(staging) else {
            removePart(staging)
            return .storageFailed
        }
        let outcome = authorityGate.commitIfAuthorized(attemptToken: attemptToken) {
            linkExclusiveLocked(staging: staging, name: name, authorityGate: authorityGate)
        }
        removePart(staging)
        return outcome
    }

    static func setQuarantine(on file: URL) -> Bool {
        var file = file
        var values = URLResourceValues()
        values.quarantineProperties = [
            kLSQuarantineAgentNameKey as String: "Vetro",
            kLSQuarantineTypeKey as String: kLSQuarantineTypeOtherAttachment as String,
            kLSQuarantineTimeStampKey as String: Date()
        ]
        return (try? file.setResourceValues(values)) != nil
    }

    private func removePart(_ staging: URL) {
        let isGone = staging.path.withCString { Darwin.unlink($0) } == 0
        if isGone, openDescriptors.isEmpty {
            openPart?.clear()
        }
    }

    private func linkExclusiveLocked(
        staging: URL,
        name: TransferBasename,
        authorityGate: CommitAuthorityGate
    ) -> DownloadsCommitResult {
        for attempt in UInt16(0) ... Self.maxNameAttempts {
            guard authorityGate.isCurrentlyAuthorized() else {
                return .revoked
            }
            let candidateName = name.candidate(attempt: attempt)
            let candidateURL = downloadsDirectory.appendingPathComponent(candidateName, isDirectory: false)
            let linkStatus: Int32 = staging.path.withCString { srcPtr in
                candidateURL.path.withCString { dstPtr in
                    Darwin.link(srcPtr, dstPtr)
                }
            }
            if linkStatus == 0 {
                return .committed(savedName: candidateName)
            }
            if errno == EEXIST {
                continue
            }
            return .storageFailed
        }
        return .nameSpaceExhausted
    }

    func discard(staging: URL) async {
        if let fd = openDescriptors.removeValue(forKey: staging) {
            _ = Darwin.close(fd)
        }
        removePart(staging)
    }

    private func removeLeftovers() -> Bool {
        let folder = downloadsDirectory.appendingPathComponent(Self.stagingDirectoryName, isDirectory: true)
        guard let names = try? FileManager.default.contentsOfDirectory(atPath: folder.path) else {
            return false
        }
        return names.filter(Self.isPartName).map { name in
            folder.appendingPathComponent(name, isDirectory: false).path.withCString(Self.removeUnusedPart)
        }.allSatisfy(\.self)
    }

    private static func removeUnusedPart(_ path: UnsafePointer<CChar>) -> Bool {
        let fd = Darwin.open(path, O_RDONLY | O_EXLOCK | O_NONBLOCK | O_NOFOLLOW)
        guard fd >= 0 else {
            return false
        }
        defer { _ = Darwin.close(fd) }
        return Darwin.unlink(path) == 0
    }

    private static func isPartName(_ name: String) -> Bool {
        let ids = name.dropLast(5)
        return name.hasSuffix(".part") && ids.count == 73 && ids.dropFirst(36).first == "-"
            && UUID(uuidString: String(ids.prefix(36))) != nil && UUID(uuidString: String(ids.suffix(36))) != nil
    }

    private func ensurePrivateStagingDirectory() throws(DownloadsStagingError) -> URL {
        let stagingDir = downloadsDirectory.appendingPathComponent(Self.stagingDirectoryName, isDirectory: true)
        do {
            try FileManager.default.createDirectory(
                at: stagingDir,
                withIntermediateDirectories: true,
                attributes: [.posixPermissions: NSNumber(value: Int16(0o700))]
            )
        } catch {
            throw .stagingDirectoryUnavailable
        }
        var statInfo = stat()
        let statResult = stagingDir.path.withCString { Darwin.lstat($0, &statInfo) }
        guard statResult == 0, (statInfo.st_mode & S_IFMT) == S_IFDIR else {
            throw .stagingDirectoryUnavailable
        }
        return stagingDir
    }
}
