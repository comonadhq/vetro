import CoreProtocol
import Darwin
import Foundation
import Synchronization

private struct AuditReservationState {
    var reservedFinalBytesByRequest: [UUID: Int] = [:]

    var totalReservedBytes: Int {
        reservedFinalBytesByRequest.values.reduce(0) { $0.saturatingAdd($1) }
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

    @discardableResult
    func reserveForConfirm(_ attempt: CareAuditAttempt) -> Bool {
        guard let lineData = encodeAttemptLine(attempt),
              let worstFinalBytes = worstCaseFinalRecordByteCount(for: attempt)
        else {
            return false
        }
        let pairBytes = lineData.count.saturatingAdd(worstFinalBytes)
        guard pairBytes <= maxFileBytes else {
            return false
        }
        return state.withLock { reservation in
            guard ensureAuditDirectoryLocked(), canRotateDestinationLocked() else {
                return false
            }
            let existingForRequest = reservation.reservedFinalBytesByRequest[attempt.requestID] ?? 0
            let otherReserved = reservation.totalReservedBytes - existingForRequest
            let totalNeeded = pairBytes.saturatingAdd(otherReserved)
            guard totalNeeded <= maxFileBytes else {
                return false
            }
            let reservedAfterWrite = otherReserved.saturatingAdd(worstFinalBytes)
            guard appendLocked(
                lineData,
                requiredHeadroomBytes: totalNeeded,
                reservedAfterWrite: reservedAfterWrite
            ) else {
                return false
            }
            reservation.reservedFinalBytesByRequest[attempt.requestID] = worstFinalBytes
            return true
        }
    }

    @discardableResult
    func record(_ attempt: CareAuditAttempt) -> Bool {
        guard let lineData = encodeAttemptLine(attempt) else {
            return false
        }
        return state.withLock { reservation in
            let ownReserved = reservation.reservedFinalBytesByRequest.removeValue(forKey: attempt.requestID)
            let remainingReserved = reservation.totalReservedBytes
            let requiredHeadroom = lineData.count.saturatingAdd(remainingReserved)
            guard requiredHeadroom <= maxFileBytes else {
                if let ownReserved {
                    reservation.reservedFinalBytesByRequest[attempt.requestID] = ownReserved
                }
                return false
            }
            let ok = appendLocked(
                lineData,
                requiredHeadroomBytes: requiredHeadroom,
                reservedAfterWrite: remainingReserved
            )
            if !ok, let ownReserved {
                reservation.reservedFinalBytesByRequest[attempt.requestID] = ownReserved
            }
            return ok
        }
    }

    func readEntries() -> [CareAuditEntry] {
        state.withLock { _ in
            readEntriesLocked(from: rotatedFileURL) + readEntriesLocked(from: activeFileURL)
        }
    }

    private func worstCaseFinalRecordByteCount(for attempt: CareAuditAttempt) -> Int? {
        var worstDenials: [CareAuditDenial] = []
        worstDenials.reserveCapacity(attempt.paths.count * 2)
        for path in attempt.paths {
            worstDenials.append(CareAuditDenial(path: path, reason: "audit_log_protected"))
            let recoveryPlaceholder = String(repeating: "x", count: max(path.utf8.count + 96, 160))
            worstDenials.append(CareAuditDenial(path: recoveryPlaceholder, reason: "rollback_recovered"))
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
        reservedAfterWrite: Int
    ) -> Bool {
        guard ensureAuditDirectoryLocked() else {
            return false
        }
        if shouldRotate(incomingByteCount: requiredHeadroomBytes) {
            guard rotateLocked() else {
                return false
            }
        }
        return writeAppendNoFollow(lineData, to: activeFileURL, reservedAfterWrite: reservedAfterWrite)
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

    private func shouldRotate(incomingByteCount: Int) -> Bool {
        var fileStat = stat()
        guard lstat(activeFileURL.path, &fileStat) == 0, (fileStat.st_mode & S_IFMT) == S_IFREG else {
            return false
        }
        let currentSize = Int(max(0, fileStat.st_size))
        return currentSize > 0 && currentSize.saturatingAdd(incomingByteCount) > maxFileBytes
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
