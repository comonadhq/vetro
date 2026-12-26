import CoreProtocol
import CryptoKit
import Foundation
import NetworkAdapters

struct FileConnection: Sendable {
    let name: String
    let maximumBytes: UInt64
    let roundTrip: @Sendable () async -> Duration?
}

private func sleepFileDropClock<C: Clock>(on clock: C, duration: Duration) async throws where C.Duration == Duration {
    try await clock.sleep(for: duration)
}

private func elapsedTime<C: Clock>(on clock: C) -> @Sendable () -> Duration where C.Duration == Duration {
    let start = clock.now
    return { start.duration(to: clock.now) }
}

private struct Refusal: Error {
    let progress: ClientFileTransferProgress
}

private struct SourceFile {
    let url: URL
    let name: TransferBasename
    let size: FileByteCount

    var unreadable: Refusal {
        Refusal(progress: .unsent(fileName: name.value, reason: .unreadable))
    }
}

actor ClientFileDropSender {
    typealias BulkSender = @Sendable (BulkFrame) async throws(NetworkAdapterError) -> Void
    typealias ProgressSink = @Sendable (ClientFileTransferProgress) async -> Void

    private struct ActiveTransfer {
        let id: FileTransferID
        let fileName: String
        var creditLimit: UInt64 = 0
        var hostTerminalStatus: FileTransferStatus?
        var localFailure: FileTransferFailure?
        var hasCommittedComplete = false
        var statusWaiter: CheckedContinuation<Void, Never>?
        var waitGeneration: UInt64 = 0
        var timedOutGeneration: UInt64 = 0

        var hasTerminalState: Bool {
            hostTerminalStatus != nil || localFailure != nil
        }
    }

    private static let hashPieceBytes: UInt64 = 1024 * 1024
    private static let slowDiskBytesPerSecond: UInt64 = 50_000_000
    private static let leastBytesForSpeed: UInt64 = 10_000_000
    private static let reportPause = Duration.milliseconds(250)

    private let creditTimeout: Duration
    private let clock: any Clock<Duration>
    private let elapsed: @Sendable () -> Duration
    private var active: ActiveTransfer?
    private var knownSpeeds: [String: TransferSpeed] = [:]

    init(creditTimeout: Duration = .seconds(15), clock: any Clock<Duration> = ContinuousClock()) {
        self.creditTimeout = creditTimeout
        self.clock = clock
        elapsed = elapsedTime(on: clock)
    }

    func sendFile(
        at url: URL,
        over connection: FileConnection,
        makeOffer: @Sendable (FileOffer) throws -> BulkFrame = { .offer($0) },
        sendBulk: @escaping BulkSender,
        onProgress: @escaping ProgressSink
    ) async {
        let rawName = url.lastPathComponent
        guard active == nil else {
            await onProgress(.failed(fileName: rawName, failure: .busy))
            return
        }
        let transferID = FileTransferID(UUID())
        active = ActiveTransfer(id: transferID, fileName: rawName)
        defer {
            clearActiveIfMatches(transferID)
        }
        await onProgress(.preparing(fileName: rawName))
        let didStartScope = url.startAccessingSecurityScopedResource()
        defer {
            if didStartScope {
                url.stopAccessingSecurityScopedResource()
            }
        }
        do throws(Refusal) {
            try refuseWhenCancelled(fileName: rawName)
            let file = try Self.check(url, maximumBytes: connection.maximumBytes)
            let speed = await expectedSpeed(for: file.size, over: connection)
            try refuseWhenCancelled(fileName: rawName)
            if let speed {
                await onProgress(.sending(file.sending(transferID, sentBytes: 0, speed: speed)))
            }
            let digest = try await digest(of: file)
            let offer = FileOffer(transferID: transferID, name: file.name, size: file.size, digest: digest)
            guard let frame = try? makeOffer(offer) else {
                throw file.unreadable
            }
            try await send(frame, fileName: file.name.value, sendBulk: sendBulk)
            if let failure = active?.localFailure {
                try await send(.cancel(transferID, failure), fileName: file.name.value, sendBulk: sendBulk)
                throw Refusal(progress: .failed(fileName: file.name.value, failure: failure))
            }
            let measured = try await streamPieces(
                of: file,
                as: transferID,
                meter: TransferMeter(speed: speed),
                sendBulk: sendBulk,
                onProgress: onProgress
            )
            if case .measured = measured {
                knownSpeeds[connection.name] = measured
            }
            await onProgress(commitAndAwaitFinalStatus(offer: offer, sendBulk: sendBulk, onProgress: onProgress))
        } catch {
            await onProgress(error.progress)
        }
    }

    func receiveStatus(_ status: FileTransferStatus) {
        guard var current = active, status.matches(id: current.id) else {
            return
        }
        switch status {
        case let .credit(_, limit):
            current.creditLimit = max(current.creditLimit, limit)
        case .saved, .failed, .needsSpace:
            current.hostTerminalStatus = status
        }
        let waiter = current.statusWaiter
        current.statusWaiter = nil
        active = current
        waiter?.resume()
    }

    func cancel(failure: FileTransferFailure, sendBulk: BulkSender?) async {
        guard var current = active else {
            return
        }
        if current.hasCommittedComplete, failure == .cancelledByClient {
            return
        }
        let transferID = current.id
        current.localFailure = failure
        let waiter = current.statusWaiter
        current.statusWaiter = nil
        active = current
        waiter?.resume()
        if !current.hasCommittedComplete, let sendBulk {
            try? await sendBulk(.cancel(transferID, failure))
        }
    }

    private func streamPieces(
        of file: SourceFile,
        as transferID: FileTransferID,
        meter startMeter: TransferMeter,
        sendBulk: @escaping BulkSender,
        onProgress: @escaping ProgressSink
    ) async throws(Refusal) -> TransferSpeed? {
        guard let handle = try? FileHandle(forReadingFrom: file.url) else {
            try? await sendBulk(.cancel(transferID, .storage))
            throw file.unreadable
        }
        defer { try? handle.close() }
        var meter = startMeter
        var lastReport = Duration.zero
        var offset: UInt64 = 0
        while offset < file.size.value {
            let limit = try await creditLimit(above: offset, of: file, as: transferID, sendBulk: sendBulk)
            if offset == 0 {
                lastReport = elapsed()
                meter.add(sentBytes: 0, at: lastReport)
            }
            let end = min(limit, file.size.value, offset + UInt64(FileChunk.maxBytes))
            guard let bytes = try? handle.piece(upToCount: Int(end - offset)) else {
                try? await sendBulk(.cancel(transferID, .storage))
                throw file.unreadable
            }
            guard let chunk = try? FileChunk(transferID: transferID, offset: offset, bytes: bytes) else {
                try? await sendBulk(.cancel(transferID, .integrity))
                throw Refusal(progress: .failed(fileName: file.name.value, failure: .integrity))
            }
            try await send(.chunk(chunk), fileName: file.name.value, sendBulk: sendBulk)
            offset = chunk.endOffset
            let now = elapsed()
            if offset == file.size.value || now - lastReport >= Self.reportPause {
                lastReport = now
                meter.add(sentBytes: offset, at: now)
                await onProgress(.sending(file.sending(transferID, sentBytes: offset, speed: meter.speed)))
            }
        }
        return meter.speed
    }

    private func commitAndAwaitFinalStatus(
        offer: FileOffer,
        sendBulk: @escaping BulkSender,
        onProgress: @escaping ProgressSink
    ) async -> ClientFileTransferProgress {
        await onProgress(.verifying(transferID: offer.transferID, fileName: offer.name.value))
        guard var current = active, current.id == offer.transferID else {
            return .failed(fileName: offer.name.value, failure: .disconnected)
        }
        if let terminal = current.hostTerminalStatus {
            return progressForTerminal(terminal, fileName: offer.name.value)
        }
        if let failure = current.localFailure {
            return .failed(fileName: offer.name.value, failure: failure)
        }
        current.hasCommittedComplete = true
        active = current
        do {
            try await sendBulk(.complete(offer.transferID))
        } catch {
            return .unconfirmed(fileName: offer.name.value)
        }
        return await waitForFinalStatus(of: offer)
    }

    private enum CreditWaitOutcome {
        case granted(UInt64)
        case terminal(FileTransferStatus)
        case timedOut
    }

    private func waitForCreditAbove(_ offset: UInt64, transferID: FileTransferID) async -> CreditWaitOutcome {
        while let current = active, current.id == transferID {
            if let terminal = current.hostTerminalStatus {
                return .terminal(terminal)
            }
            if let failure = current.localFailure {
                return .terminal(.failed(transferID, failure))
            }
            if current.creditLimit > offset {
                return .granted(current.creditLimit)
            }
            let didTimeout = await waitForStatusOrTimeout(transferID: transferID, limit: creditTimeout)
            if didTimeout {
                return .timedOut
            }
        }
        return .terminal(.failed(transferID, .disconnected))
    }

    private func waitForFinalStatus(of offer: FileOffer) async -> ClientFileTransferProgress {
        let fileName = offer.name.value
        let limit = creditTimeout + .seconds(Int(offer.size.value / Self.slowDiskBytesPerSecond))
        while let current = active, current.id == offer.transferID {
            if let terminal = current.hostTerminalStatus {
                return progressForTerminal(terminal, fileName: fileName)
            }
            if current.localFailure != nil {
                return .unconfirmed(fileName: fileName)
            }
            let didTimeout = await waitForStatusOrTimeout(transferID: offer.transferID, limit: limit)
            if didTimeout {
                return .unconfirmed(fileName: fileName)
            }
        }
        return .unconfirmed(fileName: fileName)
    }

    private func waitForStatusOrTimeout(transferID: FileTransferID, limit: Duration) async -> Bool {
        guard var starting = active, starting.id == transferID else {
            return false
        }
        starting.waitGeneration &+= 1
        let generation = starting.waitGeneration
        let beforeCredit = starting.creditLimit
        active = starting

        let timeoutClock = clock
        let timeoutTask = Task { [weak self] in
            do {
                try await sleepFileDropClock(on: timeoutClock, duration: limit)
                await self?.wakeStatusWaiterForTimeout(transferID: transferID, generation: generation)
            } catch {
                return
            }
        }
        defer { timeoutTask.cancel() }

        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            guard var current = active,
                  current.id == transferID,
                  !current.hasTerminalState,
                  current.creditLimit <= beforeCredit,
                  current.timedOutGeneration != generation
            else {
                continuation.resume()
                return
            }
            current.statusWaiter = continuation
            active = current
        }
        guard let latest = active, latest.id == transferID else {
            return false
        }
        if latest.hasTerminalState || latest.creditLimit > beforeCredit {
            return false
        }
        return latest.timedOutGeneration == generation
    }

    private func wakeStatusWaiterForTimeout(transferID: FileTransferID, generation: UInt64) {
        guard var current = active, current.id == transferID, current.waitGeneration == generation else {
            return
        }
        current.timedOutGeneration = generation
        let waiter = current.statusWaiter
        current.statusWaiter = nil
        active = current
        waiter?.resume()
    }

    private func clearActiveIfMatches(_ transferID: FileTransferID) {
        if active?.id == transferID {
            active?.statusWaiter?.resume()
            active = nil
        }
    }

    private func progressForTerminal(_ status: FileTransferStatus, fileName: String) -> ClientFileTransferProgress {
        switch status {
        case let .saved(_, savedName):
            .saved(fileName: savedName)
        case let .failed(_, failure):
            .failed(fileName: fileName, failure: failure)
        case let .needsSpace(_, missingBytes):
            .unsent(fileName: fileName, reason: .macNeedsSpace(missingBytes: missingBytes))
        case .credit:
            .failed(fileName: fileName, failure: .protocolViolation)
        }
    }
}

private extension ClientFileDropSender {
    func creditLimit(
        above offset: UInt64,
        of file: SourceFile,
        as transferID: FileTransferID,
        sendBulk: BulkSender
    ) async throws(Refusal) -> UInt64 {
        switch await waitForCreditAbove(offset, transferID: transferID) {
        case let .granted(limit):
            limit
        case let .terminal(status):
            throw Refusal(progress: progressForTerminal(status, fileName: file.name.value))
        case .timedOut:
            try? await sendBulk(.cancel(transferID, .creditTimeout))
            throw Refusal(progress: .failed(fileName: file.name.value, failure: .creditTimeout))
        }
    }

    func send(_ frame: BulkFrame, fileName: String, sendBulk: BulkSender) async throws(Refusal) {
        do {
            try await sendBulk(frame)
        } catch {
            throw Refusal(progress: .failed(fileName: fileName, failure: .disconnected))
        }
    }

    func expectedSpeed(for size: FileByteCount, over connection: FileConnection) async -> TransferSpeed? {
        guard size.value >= Self.leastBytesForSpeed else {
            return nil
        }
        let limit = await connection.roundTrip().map(TransferSpeed.limit(roundTrip:))
        return [knownSpeeds[connection.name], limit].compactMap(\.self).min { $0.bytesPerSecond < $1.bytesPerSecond }
    }

    func refuseWhenCancelled(fileName: String) throws(Refusal) {
        if let failure = active?.localFailure {
            throw Refusal(progress: .failed(fileName: fileName, failure: failure))
        }
    }

    func digest(of file: SourceFile) async throws(Refusal) -> FileSHA256Digest {
        guard let handle = try? FileHandle(forReadingFrom: file.url) else {
            throw file.unreadable
        }
        defer { try? handle.close() }
        var hasher = SHA256()
        var left = file.size.value
        while left > 0 {
            guard let piece = try? handle.piece(upToCount: Int(min(left, Self.hashPieceBytes))), !piece.isEmpty else {
                throw file.unreadable
            }
            hasher.update(data: piece)
            left -= UInt64(piece.count)
            await Task.yield()
            try refuseWhenCancelled(fileName: file.name.value)
        }
        guard let digest = try? FileSHA256Digest(Data(hasher.finalize())) else {
            throw file.unreadable
        }
        return digest
    }

    static func check(_ url: URL, maximumBytes: UInt64) throws(Refusal) -> SourceFile {
        let rawName = url.lastPathComponent
        guard let name = try? TransferBasename(rawName) else {
            throw Refusal(progress: .unsent(fileName: rawName, reason: .badName))
        }
        let bytes = try? FileHandle(forReadingFrom: url).seekToEnd()
        guard let bytes, bytes > 0 else {
            throw Refusal(progress: .unsent(fileName: rawName, reason: .unreadable))
        }
        guard let size = try? FileByteCount(bytes) else {
            throw Refusal(progress: .failed(fileName: rawName, failure: .tooLarge))
        }
        guard bytes <= maximumBytes else {
            throw Refusal(progress: .unsent(fileName: rawName, reason: .macTakesLess))
        }
        return SourceFile(url: url, name: name, size: size)
    }
}

private extension SourceFile {
    func sending(_ id: FileTransferID, sentBytes: UInt64, speed: TransferSpeed?) -> ClientFileSending {
        ClientFileSending(
            transferID: id,
            fileName: name.value,
            sentBytes: sentBytes,
            totalBytes: size.value,
            speed: speed
        )
    }
}

private extension FileHandle {
    func piece(upToCount count: Int) throws -> Data {
        try autoreleasepool { try read(upToCount: count) ?? Data() }
    }
}

private extension FileTransferStatus {
    func matches(id: FileTransferID) -> Bool {
        switch self {
        case let .credit(transferID, _), let .saved(transferID, _), let .failed(transferID, _),
             let .needsSpace(transferID, _):
            transferID == id
        }
    }
}
