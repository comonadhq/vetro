import CoreProtocol
import Darwin
import Foundation
import Synchronization

private struct AuditReservationState {
    var reservedFinalBytesByToken: [UUID: Int] = [:]

    var totalReservedBytes: Int {
        reservedFinalBytesByToken.values.reduce(0) { $0.saturatingAdd($1) }
    }
}

final class HostAuditLog: CareAuditLogging {
    static let defaultMaxFileBytes = 1_048_576
    static let activeFileName = "care-audit.jsonl"
    static let rotatedFileName = "care-audit.1.jsonl"

    let directoryURL: URL
    let activeFileURL: URL
    let rotatedFileURL: URL
    let maxFileBytes: Int

    var protectedDirectoryPath: String {
        directoryURL.path
    }

    private let state = Mutex<AuditReservationState>(AuditReservationState())
    private let now: @Sendable () -> Date

    init(
        directoryURL: URL,
        maxFileBytes: Int = HostAuditLog.defaultMaxFileBytes,
        now: @escaping @Sendable () -> Date = Date.init
    ) {
        self.directoryURL = directoryURL.standardizedFileURL
        activeFileURL = self.directoryURL.appendingPathComponent(Self.activeFileName, isDirectory: false)
        rotatedFileURL = self.directoryURL.appendingPathComponent(Self.rotatedFileName, isDirectory: false)
        self.maxFileBytes = max(256, maxFileBytes)
        self.now = now
    }

    static func defaultApplicationSupportDirectory(
        bundleIdentifier: String = Bundle.main.bundleIdentifier ?? "uk.co.comonad.vetro.host",
        homeDirectoryURL: URL = FileManager.default.homeDirectoryForCurrentUser
    ) -> URL {
        homeDirectoryURL
            .appendingPathComponent("Library", isDirectory: true)
            .appendingPathComponent("Application Support", isDirectory: true)
            .appendingPathComponent(bundleIdentifier, isDirectory: true)
            .appendingPathComponent("care-audit", isDirectory: true)
    }

    func reserveForRead(_ attempt: CareAuditAttempt) -> CareAuditReservationToken? {
        guard let doneBytes = encodeAttemptLine(attempt)?.count,
              let refusalBytes = worstCaseReadRefusalByteCount(for: attempt)
        else {
            return nil
        }
        let neededBytes = max(doneBytes, refusalBytes)
        guard neededBytes <= maxFileBytes else {
            return nil
        }
        return state.withLock { reservation in
            guard ensureAuditDirectoryLocked(),
                  canRotateDestinationLocked(),
                  let cleanSize = repairActiveFileTailLocked()
            else {
                return nil
            }
            let otherReserved = reservation.totalReservedBytes
            let totalNeeded = neededBytes.saturatingAdd(otherReserved)
            guard totalNeeded <= maxFileBytes else {
                return nil
            }
            if cleanSize > 0, cleanSize.saturatingAdd(totalNeeded) > maxFileBytes {
                guard reservation.reservedFinalBytesByToken.isEmpty, rotateLocked() else {
                    return nil
                }
            }
            guard verifyActiveFileWritableLocked(requiredHeadroomBytes: totalNeeded) else {
                return nil
            }
            let token = CareAuditReservationToken()
            reservation.reservedFinalBytesByToken[token.id] = neededBytes
            return token
        }
    }

    func reserveForConfirm(_ attempt: CareAuditAttempt) -> CareAuditReservationToken? {
        guard let lineData = encodeAttemptLine(attempt),
              let worstFinalBytes = worstCaseFinalRecordByteCount(for: attempt)
        else {
            return nil
        }
        let pairBytes = lineData.count.saturatingAdd(worstFinalBytes)
        guard pairBytes <= maxFileBytes else {
            return nil
        }
        return state.withLock { reservation in
            guard ensureAuditDirectoryLocked(), canRotateDestinationLocked() else {
                return nil
            }
            let otherReserved = reservation.totalReservedBytes
            let totalNeeded = pairBytes.saturatingAdd(otherReserved)
            guard totalNeeded <= maxFileBytes else {
                return nil
            }
            let reservedAfterWrite = otherReserved.saturatingAdd(worstFinalBytes)
            guard appendLocked(
                lineData,
                requiredHeadroomBytes: totalNeeded,
                reservedAfterWrite: reservedAfterWrite,
                allowRotation: reservation.reservedFinalBytesByToken.isEmpty
            ) else {
                return nil
            }
            let token = CareAuditReservationToken()
            reservation.reservedFinalBytesByToken[token.id] = worstFinalBytes
            return token
        }
    }

    @discardableResult
    func completeConfirm(_ attempt: CareAuditAttempt, reservation token: CareAuditReservationToken) -> Bool {
        let encoded = encodeAttemptLine(attempt)
        return state.withLock { reservation in
            guard reservation.reservedFinalBytesByToken.removeValue(forKey: token.id) != nil,
                  let lineData = encoded else {
                return false
            }
            let remainingReserved = reservation.totalReservedBytes
            let requiredHeadroom = lineData.count.saturatingAdd(remainingReserved)
            guard requiredHeadroom <= maxFileBytes else {
                return false
            }
            return appendLocked(
                lineData,
                requiredHeadroomBytes: requiredHeadroom,
                reservedAfterWrite: remainingReserved,
                allowRotation: reservation.reservedFinalBytesByToken.isEmpty
            )
        }
    }

    @discardableResult
    func record(_ attempt: CareAuditAttempt) -> Bool {
        guard let lineData = encodeAttemptLine(attempt) else {
            return false
        }
        return state.withLock { reservation in
            let remainingReserved = reservation.totalReservedBytes
            let requiredHeadroom = lineData.count.saturatingAdd(remainingReserved)
            guard requiredHeadroom <= maxFileBytes else {
                return false
            }
            return appendLocked(
                lineData,
                requiredHeadroomBytes: requiredHeadroom,
                reservedAfterWrite: remainingReserved,
                allowRotation: reservation.reservedFinalBytesByToken.isEmpty
            )
        }
    }

    func readEntries() -> [CareAuditEntry] {
        state.withLock { _ in
            readEntriesLocked(from: rotatedFileURL) + readEntriesLocked(from: activeFileURL)
        }
    }

    private func worstCaseReadRefusalByteCount(for attempt: CareAuditAttempt) -> Int? {
        let refusal = CareAuditAttempt(
            deviceName: attempt.deviceName,
            peerKeyFingerprint: attempt.peerKeyFingerprint,
            sessionID: attempt.sessionID,
            requestID: attempt.requestID,
            previewID: attempt.previewID,
            action: attempt.action,
            paths: [],
            denials: [CareAuditDenial(path: nil, reason: "refused_stale_preview")],
            result: .refusedStalePreview
        )
        return encodeAttemptLine(refusal)?.count
    }

    private func verifyActiveFileWritableLocked(requiredHeadroomBytes: Int) -> Bool {
        let fd = open(activeFileURL.path, O_RDWR | O_CREAT | O_NOFOLLOW | O_NONBLOCK, mode_t(0o600))
        guard fd >= 0 else {
            return false
        }
        defer { close(fd) }
        var fileStat = stat()
        guard fstat(fd, &fileStat) == 0,
              (fileStat.st_mode & S_IFMT) == S_IFREG,
              fileStat.st_size >= 0,
              fileStat.st_size <= maxFileBytes
        else {
            return false
        }
        return Int(fileStat.st_size).saturatingAdd(requiredHeadroomBytes) <= maxFileBytes
    }

    private func worstCaseFinalRecordByteCount(for attempt: CareAuditAttempt) -> Int? {
        var worstDenials: [CareAuditDenial] = []
        worstDenials.reserveCapacity(max(1, attempt.paths.count * 2))
        let stageRecoveryTail = "/.vetro-care-stage-00000000-0000-0000-0000-000000000000"
            + "/vetro-recovered-00000000-item-00000000-0000-0000-0000-000000000000.app"
        if attempt.paths.isEmpty {
            worstDenials.append(CareAuditDenial(path: nil, reason: "refused_stale_preview"))
        } else {
            for path in attempt.paths {
                worstDenials.append(CareAuditDenial(path: path, reason: "refused_stale_preview"))
                worstDenials.append(CareAuditDenial(path: path + stageRecoveryTail, reason: "rollback_recovered"))
            }
        }
        let worstFinal = CareAuditAttempt(
            deviceName: attempt.deviceName,
            peerKeyFingerprint: attempt.peerKeyFingerprint,
            sessionID: attempt.sessionID,
            requestID: attempt.requestID,
            previewID: attempt.previewID,
            action: attempt.action,
            paths: attempt.paths,
            denials: worstDenials,
            result: .refusedStalePreview,
            removedCount: UInt32.max,
            freedBytes: UInt64.max
        )
        return encodeAttemptLine(worstFinal)?.count
    }

    private func encodeAttemptLine(_ attempt: CareAuditAttempt) -> Data? {
        let entry = makeCareAuditEntry(from: attempt, timestamp: now())
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        guard var lineData = try? encoder.encode(entry) else {
            return nil
        }
        lineData.append(0x0A)
        guard lineData.count <= maxFileBytes else {
            return nil
        }
        return lineData
    }

    private func appendLocked(
        _ lineData: Data,
        requiredHeadroomBytes: Int,
        reservedAfterWrite: Int,
        allowRotation: Bool
    ) -> Bool {
        guard ensureAuditDirectoryLocked(),
              let cleanSize = repairActiveFileTailLocked()
        else {
            return false
        }
        if cleanSize > 0, cleanSize.saturatingAdd(requiredHeadroomBytes) > maxFileBytes {
            guard allowRotation, rotateLocked() else {
                return false
            }
        }
        return writeAppendNoFollow(lineData, to: activeFileURL, reservedAfterWrite: reservedAfterWrite)
    }

    private func repairActiveFileTailLocked() -> Int? {
        let fd = open(activeFileURL.path, O_RDWR | O_NOFOLLOW | O_NONBLOCK)
        if fd < 0 {
            return errno == ENOENT ? 0 : nil
        }
        defer { close(fd) }
        var fileStat = stat()
        guard fstat(fd, &fileStat) == 0,
              (fileStat.st_mode & S_IFMT) == S_IFREG,
              fileStat.st_size >= 0,
              fileStat.st_size <= maxFileBytes
        else {
            return nil
        }
        return repairTrailingIncompleteLineLocked(fd: fd, initialSize: Int(fileStat.st_size))
    }

    private func ensureAuditDirectoryLocked() -> Bool {
        var dirStat = stat()
        if lstat(directoryURL.path, &dirStat) == 0 {
            return (dirStat.st_mode & S_IFMT) == S_IFDIR
        }
        do {
            try FileManager.default.createDirectory(
                at: directoryURL,
                withIntermediateDirectories: true,
                attributes: [.posixPermissions: 0o700]
            )
            guard lstat(directoryURL.path, &dirStat) == 0 else {
                return false
            }
            return (dirStat.st_mode & S_IFMT) == S_IFDIR
        } catch {
            return false
        }
    }

    private func canRotateDestinationLocked() -> Bool {
        var rotatedStat = stat()
        if lstat(rotatedFileURL.path, &rotatedStat) == 0,
           (rotatedStat.st_mode & S_IFMT) == S_IFDIR {
            return false
        }
        return true
    }

    private func rotateLocked() -> Bool {
        var activeStat = stat()
        guard lstat(activeFileURL.path, &activeStat) == 0,
              (activeStat.st_mode & S_IFMT) == S_IFREG,
              canRotateDestinationLocked()
        else {
            return false
        }
        return Darwin.rename(activeFileURL.path, rotatedFileURL.path) == 0
    }
}

private extension HostAuditLog {
    func writeAppendNoFollow(_ data: Data, to url: URL, reservedAfterWrite: Int) -> Bool {
        let flags = O_RDWR | O_CREAT | O_NOFOLLOW | O_NONBLOCK
        let fd = open(url.path, flags, mode_t(0o600))
        guard fd >= 0 else {
            return false
        }
        defer { close(fd) }
        var fileStat = stat()
        guard fstat(fd, &fileStat) == 0,
              (fileStat.st_mode & S_IFMT) == S_IFREG,
              fileStat.st_size >= 0,
              fileStat.st_size <= maxFileBytes,
              let cleanSize = repairTrailingIncompleteLineLocked(fd: fd, initialSize: Int(fileStat.st_size)),
              cleanSize.saturatingAdd(data.count).saturatingAdd(reservedAfterWrite) <= maxFileBytes
        else {
            return false
        }
        guard writeAll(data, to: fd, atOffset: cleanSize), fsync(fd) == 0 else {
            _ = ftruncate(fd, off_t(cleanSize))
            _ = fsync(fd)
            return false
        }
        return true
    }

    func repairTrailingIncompleteLineLocked(fd: Int32, initialSize: Int) -> Int? {
        guard initialSize > 0 else {
            return 0
        }
        guard let existing = readAll(from: fd, byteCount: initialSize) else {
            return nil
        }
        let decoder = JSONDecoder()
        if existing.last == 0x0A {
            let lineStart = existing.dropLast().lastIndex(of: 0x0A).map { $0 + 1 } ?? 0
            let lastLine = existing[lineStart ..< (existing.count - 1)]
            if (try? decoder.decode(CareAuditEntry.self, from: Data(lastLine))) != nil {
                return initialSize
            }
        }
        var searchEnd = existing.count
        var validEnd = 0
        while searchEnd > 0 {
            guard let newlineIndex = existing[0 ..< searchEnd].lastIndex(of: 0x0A) else {
                break
            }
            let prevStart = existing[0 ..< newlineIndex].lastIndex(of: 0x0A).map { $0 + 1 } ?? 0
            let candidate = existing[prevStart ..< newlineIndex]
            if (try? decoder.decode(CareAuditEntry.self, from: Data(candidate))) != nil {
                validEnd = newlineIndex + 1
                break
            }
            searchEnd = newlineIndex
        }
        guard ftruncate(fd, off_t(validEnd)) == 0, fsync(fd) == 0 else {
            return nil
        }
        return validEnd
    }

    func writeAll(_ data: Data, to fd: Int32, atOffset startOffset: Int) -> Bool {
        data.withUnsafeBytes { rawBuffer -> Bool in
            guard let baseAddress = rawBuffer.baseAddress else {
                return true
            }
            var offset = 0
            while offset < rawBuffer.count {
                let written = Darwin.pwrite(
                    fd,
                    baseAddress.advanced(by: offset),
                    rawBuffer.count - offset,
                    off_t(startOffset + offset)
                )
                if written < 0 {
                    if errno == EINTR { continue }
                    return false
                }
                if written == 0 {
                    return false
                }
                offset += written
            }
            return true
        }
    }

    func readAll(from fd: Int32, byteCount: Int) -> Data? {
        var buffer = Data(count: byteCount)
        var totalRead = 0
        let ok = buffer.withUnsafeMutableBytes { rawBuffer -> Bool in
            guard let base = rawBuffer.baseAddress else {
                return false
            }
            while totalRead < byteCount {
                let count = Darwin.pread(fd, base.advanced(by: totalRead), byteCount - totalRead, off_t(totalRead))
                if count < 0 {
                    if errno == EINTR { continue }
                    return false
                }
                if count == 0 { break }
                totalRead += count
            }
            return totalRead == byteCount
        }
        return ok ? buffer : nil
    }

    func readEntriesLocked(from url: URL) -> [CareAuditEntry] {
        let fd = open(url.path, O_RDONLY | O_NOFOLLOW | O_NONBLOCK)
        guard fd >= 0 else {
            return []
        }
        defer { close(fd) }
        var fileStat = stat()
        guard fstat(fd, &fileStat) == 0,
              (fileStat.st_mode & S_IFMT) == S_IFREG,
              fileStat.st_size > 0,
              fileStat.st_size <= maxFileBytes,
              let bytes = readAll(from: fd, byteCount: Int(fileStat.st_size)),
              let content = String(data: bytes, encoding: .utf8)
        else {
            return []
        }
        let decoder = JSONDecoder()
        return content
            .split(separator: "\n", omittingEmptySubsequences: true)
            .compactMap { line in
                try? decoder.decode(CareAuditEntry.self, from: Data(line.utf8))
            }
    }
}

private extension Int {
    func saturatingAdd(_ other: Int) -> Int {
        let (sum, overflow) = addingReportingOverflow(other)
        return overflow ? Int.max : sum
    }
}
