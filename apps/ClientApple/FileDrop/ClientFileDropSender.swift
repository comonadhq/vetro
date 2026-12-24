import CoreProtocol
import CryptoKit
import Foundation
import NetworkAdapters

enum UnsentFileReason: CaseIterable, Equatable, Sendable {
    case unreadable
    case badName

    var message: LocalizedStringResource {
        switch self {
        case .unreadable:
            "Vetro cannot read this file, or the file is empty. Choose another file."
        case .badName:
            "The Mac cannot use this file name. Give the file a shorter name with no special characters."
        }
    }
}

enum ClientFileTransferProgress: Equatable, Sendable {
    case idle
    case preparing(fileName: String)
    case loading(fileName: String, fraction: Double)
    case sending(transferID: FileTransferID, fileName: String, bytesSent: UInt64, totalBytes: UInt64)
    case verifying(transferID: FileTransferID, fileName: String)
    case saved(fileName: String)
    case unconfirmed(fileName: String)
    case failed(fileName: String, failure: FileTransferFailure)
    case unsent(fileName: String, reason: UnsentFileReason)

    var isActive: Bool {
        switch self {
        case .preparing, .loading, .sending, .verifying:
            true
        case .idle, .saved, .unconfirmed, .failed, .unsent:
            false
        }
    }

    var canCancel: Bool {
        switch self {
        case .preparing, .loading, .sending:
            true
        case .idle, .verifying, .saved, .unconfirmed, .failed, .unsent:
            false
        }
    }

    var isSaved: Bool {
        if case .saved = self { true } else { false }
    }

    var isUnfinished: Bool {
        switch self {
        case .unconfirmed, .failed(_, .disconnected):
            true
        case .idle, .preparing, .loading, .sending, .verifying, .saved, .failed, .unsent:
            false
        }
    }

    var symbolName: String {
        switch self {
        case .idle, .preparing, .sending, .verifying:
            "arrow.up.doc"
        case .loading:
            "photo.on.rectangle"
        case .saved:
            "checkmark.circle"
        case .unconfirmed:
            "questionmark.circle"
        case .failed, .unsent:
            "exclamationmark.triangle"
        }
    }

    func summaryText(macName: String) -> LocalizedStringResource? {
        switch self {
        case .idle:
            return nil
        case let .preparing(name):
            return "Preparing \(name) for \(macName)…"
        case let .loading(name, fraction):
            return "Getting \(name) from Photos (\(Int(fraction * 100))%)"
        case let .sending(_, name, sent, total):
            let pct = total > 0 ? Int((Double(sent) / Double(total)) * 100.0) : 0
            return "Sending \(name) to \(macName) (\(pct)%)"
        case let .verifying(_, name):
            return "Verifying \(name) on \(macName)…"
        case let .saved(name):
            return "Saved \(name) to Downloads on \(macName)"
        case let .unconfirmed(name):
            return "\(name) sent to \(macName). Check Downloads on that Mac."
        case let .failed(name, failure):
            return "\(name) for \(macName): \(Self.failureMessage(failure))"
        case let .unsent(name, reason):
            return "\(name) for \(macName): \(reason.message)"
        }
    }

    static func failureMessage(_ failure: FileTransferFailure) -> LocalizedStringResource {
        switch failure {
        case .cancelledByClient: "Cancelled"
        case .viewOnly: ControlRefusal.text
        case .tooLarge: "The file is larger than 100 MB. Choose a smaller file."
        case .integrity: "The file arrived damaged. Send it again."
        case .storage: "The Mac could not save the file. Check its free space."
        case .protocolViolation: "The Mac did not accept the file. Send it again."
        case .disconnected: "The connection ended. Connect, then send the file again."
        case .busy: "Another file is on its way. Wait for it, or cancel it in This Mac."
        case .creditTimeout: "The Mac did not answer in time. Send the file again."
        }
    }
}

private func sleepFileDropClock<C: Clock>(on clock: C, duration: Duration) async throws where C.Duration == Duration {
    try await clock.sleep(for: duration)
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

    private let creditTimeout: Duration
    private let clock: any Clock<Duration>
    private var active: ActiveTransfer?

    init(creditTimeout: Duration = .seconds(15), clock: any Clock<Duration> = ContinuousClock()) {
        self.creditTimeout = creditTimeout
        self.clock = clock
    }

    func sendFile(
        at url: URL,
        image: ClientImageShape? = nil,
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
        if let failure = active?.localFailure {
            await onProgress(.failed(fileName: rawName, failure: failure))
            return
        }
        let didStartScope = url.startAccessingSecurityScopedResource()
        defer {
            if didStartScope {
                url.stopAccessingSecurityScopedResource()
            }
        }
        guard let offer = prepareOffer(at: url, rawName: rawName, transferID: transferID) else {
            await onProgress(progressForPreparationError(at: url, rawName: rawName))
            return
        }
        do {
            let imageOffer = try image?.offer(for: offer)
            try await sendBulk(imageOffer.map(BulkFrame.imageOffer) ?? .offer(offer))
            if let failure = active?.localFailure {
                try await sendBulk(.cancel(transferID, failure))
                await onProgress(.failed(fileName: offer.name.value, failure: failure))
                return
            }
            let outcome = await streamChunks(
                url: url,
                offer: offer,
                sendBulk: sendBulk,
                onProgress: onProgress
            )
            await onProgress(outcome)
        } catch {
            await onProgress(.failed(fileName: offer.name.value, failure: .disconnected))
        }
    }

    func receiveStatus(_ status: FileTransferStatus) {
        guard var current = active, status.matches(id: current.id) else {
            return
        }
        switch status {
        case let .credit(_, limit):
            current.creditLimit = max(current.creditLimit, limit)
        case .saved, .failed:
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

    private func streamChunks(
        url: URL,
        offer: FileOffer,
        sendBulk: @escaping BulkSender,
        onProgress: @escaping ProgressSink
    ) async -> ClientFileTransferProgress {
        let handle: FileHandle
        do {
            handle = try FileHandle(forReadingFrom: url)
        } catch {
            try? await sendBulk(.cancel(offer.transferID, .storage))
            return .unsent(fileName: offer.name.value, reason: .unreadable)
        }
        defer { try? handle.close() }

        var offset: UInt64 = 0
        let total = offer.size.value
        while offset < total {
            let waitOutcome = await waitForCreditAbove(offset, transferID: offer.transferID)
            switch waitOutcome {
            case let .terminal(status):
                return progressForTerminal(status, fileName: offer.name.value)
            case .timedOut:
                try? await sendBulk(.cancel(offer.transferID, .creditTimeout))
                return .failed(fileName: offer.name.value, failure: .creditTimeout)
            case let .granted(limit):
                let chunkLimit = Int(min(UInt64(FileChunk.maxBytes), min(limit, total) - offset))
                let bytes: Data
                do {
                    bytes = try handle.read(upToCount: chunkLimit) ?? Data()
                } catch {
                    try? await sendBulk(.cancel(offer.transferID, .storage))
                    return .unsent(fileName: offer.name.value, reason: .unreadable)
                }
                guard !bytes.isEmpty else {
                    try? await sendBulk(.cancel(offer.transferID, .integrity))
                    return .failed(fileName: offer.name.value, failure: .integrity)
                }
                do {
                    let chunk = try FileChunk(transferID: offer.transferID, offset: offset, bytes: bytes)
                    try await sendBulk(.chunk(chunk))
                } catch {
                    return .failed(fileName: offer.name.value, failure: .disconnected)
                }
                offset += UInt64(bytes.count)
                await onProgress(
                    .sending(
                        transferID: offer.transferID,
                        fileName: offer.name.value,
                        bytesSent: offset,
                        totalBytes: total
                    )
                )
            }
        }
        return await commitAndAwaitFinalStatus(offer: offer, sendBulk: sendBulk, onProgress: onProgress)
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
        return await waitForFinalStatus(transferID: offer.transferID, fileName: offer.name.value)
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
            let didTimeout = await waitForStatusOrTimeout(transferID: transferID)
            if didTimeout {
                return .timedOut
            }
        }
        return .terminal(.failed(transferID, .disconnected))
    }

    private func waitForFinalStatus(transferID: FileTransferID, fileName: String) async -> ClientFileTransferProgress {
        while let current = active, current.id == transferID {
            if let terminal = current.hostTerminalStatus {
                return progressForTerminal(terminal, fileName: fileName)
            }
            if current.localFailure != nil {
                return .unconfirmed(fileName: fileName)
            }
            let didTimeout = await waitForStatusOrTimeout(transferID: transferID)
            if didTimeout {
                return .unconfirmed(fileName: fileName)
            }
        }
        return .unconfirmed(fileName: fileName)
    }

    private func waitForStatusOrTimeout(transferID: FileTransferID) async -> Bool {
        guard var starting = active, starting.id == transferID else {
            return false
        }
        starting.waitGeneration &+= 1
        let generation = starting.waitGeneration
        let beforeCredit = starting.creditLimit
        active = starting

        let timeoutClock = clock
        let timeoutDuration = creditTimeout
        let timeoutTask = Task { [weak self] in
            do {
                try await sleepFileDropClock(on: timeoutClock, duration: timeoutDuration)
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
        case .credit:
            .failed(fileName: fileName, failure: .protocolViolation)
        }
    }
}

private extension ClientFileDropSender {
    func prepareOffer(at url: URL, rawName: String, transferID: FileTransferID) -> FileOffer? {
        guard let basename = try? TransferBasename(rawName),
              let handle = try? FileHandle(forReadingFrom: url)
        else {
            return nil
        }
        defer { try? handle.close() }
        var hasher = SHA256()
        var totalBytes: UInt64 = 0
        while true {
            let chunk: Data?
            do {
                chunk = try handle.read(upToCount: 65536)
            } catch {
                return nil
            }
            guard let chunk, !chunk.isEmpty else {
                break
            }
            totalBytes &+= UInt64(chunk.count)
            if totalBytes > FileByteCount.maximum {
                return nil
            }
            hasher.update(data: chunk)
        }
        guard let byteCount = try? FileByteCount(totalBytes),
              let digest = try? FileSHA256Digest(Data(hasher.finalize()))
        else {
            return nil
        }
        return FileOffer(transferID: transferID, name: basename, size: byteCount, digest: digest)
    }

    func progressForPreparationError(at url: URL, rawName: String) -> ClientFileTransferProgress {
        if (try? TransferBasename(rawName)) == nil {
            return .unsent(fileName: rawName, reason: .badName)
        }
        if let attrs = try? FileManager.default.attributesOfItem(atPath: url.path),
           let size = attrs[.size] as? NSNumber,
           size.uint64Value > FileByteCount.maximum {
            return .failed(fileName: rawName, failure: .tooLarge)
        }
        return .unsent(fileName: rawName, reason: .unreadable)
    }
}

private extension FileTransferStatus {
    func matches(id: FileTransferID) -> Bool {
        switch self {
        case let .credit(transferID, _), let .saved(transferID, _), let .failed(transferID, _):
            transferID == id
        }
    }
}
