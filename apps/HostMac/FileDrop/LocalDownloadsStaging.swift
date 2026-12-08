import CoreProtocol
import Darwin
import Foundation
import Synchronization

final class CommitAuthorityGate: Sendable {
    private struct State {
        var isRevoked = false
        var activeCommit: (token: UUID, savedName: String)?
    }

    private let state = Mutex(State())

    var isRevoked: Bool {
        state.withLock { $0.isRevoked }
    }

    func revoke() {
        state.withLock { $0.isRevoked = true }
    }

    func takeCommittedSavedName(for attemptToken: UUID) -> String? {
        state.withLock { current in
            guard let active = current.activeCommit, active.token == attemptToken else {
                return nil
            }
            current.activeCommit = nil
            return active.savedName
        }
    }

    func clearCommittedResult(for attemptToken: UUID) {
        state.withLock { current in
            if current.activeCommit?.token == attemptToken {
                current.activeCommit = nil
            }
        }
    }

    func commitIfAuthorized(
        attemptToken: UUID,
        _ body: () -> DownloadsCommitResult
    ) -> DownloadsCommitResult {
        state.withLock { current in
            if let existing = current.activeCommit, existing.token == attemptToken {
                return .committed(savedName: existing.savedName)
            }
            guard !current.isRevoked else {
                return .revoked
            }
            let result = body()
            if case let .committed(savedName) = result {
                current.activeCommit = (attemptToken, savedName)
            }
            return result
        }
    }
}

enum DownloadsStagingError: Error, Equatable, Sendable {
    case stagingDirectoryUnavailable
    case fileOpenFailed(Int32)
    case writeFailed(Int32)
}

enum DownloadsCommitResult: Equatable, Sendable {
    case committed(savedName: String)
    case revoked
    case nameSpaceExhausted
    case storageFailed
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
    private var openDescriptors: [URL: Int32] = [:]

    init(downloadsDirectory: URL? = nil) {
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

    func openStaging(for offer: FileOffer, sessionID: UUID) async throws(DownloadsStagingError) -> URL {
        let stagingDir = try ensurePrivateStagingDirectory()
        let filename = "\(sessionID.uuidString)-\(offer.transferID.rawValue.uuidString).part"
        let stagingURL = stagingDir.appendingPathComponent(filename, isDirectory: false)
        let fd = stagingURL.path.withCString { pathPtr in
            Darwin.open(pathPtr, O_CREAT | O_EXCL | O_NOFOLLOW | O_WRONLY, mode_t(0o600))
        }
        guard fd >= 0 else {
            throw .fileOpenFailed(errno)
        }
        openDescriptors[stagingURL] = fd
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
                _ = staging.path.withCString { Darwin.unlink($0) }
                return .storageFailed
            }
        }
        do {
            try FileManager.default.createDirectory(at: downloadsDirectory, withIntermediateDirectories: true)
        } catch {
            _ = staging.path.withCString { Darwin.unlink($0) }
            return .storageFailed
        }
        let outcome = authorityGate.commitIfAuthorized(attemptToken: attemptToken) {
            linkExclusiveLocked(staging: staging, name: name)
        }
        _ = staging.path.withCString { Darwin.unlink($0) }
        return outcome
    }

    private func linkExclusiveLocked(staging: URL, name: TransferBasename) -> DownloadsCommitResult {
        for attempt in UInt16(0) ... Self.maxNameAttempts {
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
        _ = staging.path.withCString { Darwin.unlink($0) }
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
