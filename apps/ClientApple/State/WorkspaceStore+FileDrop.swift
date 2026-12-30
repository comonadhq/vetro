import CoreProtocol
import Foundation
import NetworkAdapters

extension WorkspaceStore {
    var fileTransferText: LocalizedStringResource? {
        let macName = productivity.fileTransferMac?.name(among: pairedHosts) ?? String(localized: "Mac")
        return productivity.fileTransferProgress.summaryText(macName: macName)
    }

    var unfinishedFileText: LocalizedStringResource? {
        productivity.fileTransferProgress.isUnfinished ? fileTransferText : nil
    }

    var isMacLocked: Bool {
        inputBlockReason == .screenLocked
    }

    func sendFile(at url: URL) async {
        let rawName = url.lastPathComponent
        productivity.fileTransferMac = macOfSession
            ?? pairedHosts.first { $0.publicKeyHex == screenState.shownHostKey }
        guard connectionState.isConnected, let transport = activeTransport else {
            productivity.fileTransferProgress = .failed(fileName: rawName, failure: .disconnected)
            return
        }
        guard isEffectiveInputEnabled else {
            productivity.fileTransferProgress = .failed(fileName: rawName, failure: .viewOnly)
            return
        }
        guard !isMacLocked else {
            productivity.fileTransferProgress = .failed(fileName: rawName, failure: .screenLocked)
            return
        }
        let token = activeSessionToken
        await sendBulkFile(at: url, session: token, transport: transport) { [weak self] progress in
            await MainActor.run {
                guard let self, self.activeSessionToken == token else {
                    return
                }
                self.productivity.fileTransferProgress = progress
            }
        }
    }

    func sendBulkFile(
        at url: URL,
        makeOffer: @Sendable (FileOffer) throws -> BulkFrame = { .offer($0) },
        session token: UUID,
        transport: any ClientTransportSession,
        isAllowed: @escaping @MainActor @Sendable () -> Bool = { true },
        onProgress: @escaping ClientFileDropSender.ProgressSink
    ) async {
        await fileDropSender.sendFile(
            at: url,
            over: FileConnection(
                name: "\(activeConnectedHostPublicKeyHex ?? "") \(activeTransportRoute?.priorityRank ?? 0)",
                maximumBytes: FileByteCount.maximum(for: sessionStateMachine.negotiatedFeatures ?? []),
                roundTrip: { [weak self] in await self?.measureRoundTrip() }
            ),
            makeOffer: makeOffer,
            sendBulk: { [weak self] bulkFrame throws(NetworkAdapterError) in
                let isStillValid = await MainActor.run {
                    guard let self else { return false }
                    return self.activeSessionToken == token && self.connectionState.isConnected && isAllowed()
                }
                guard isStillValid else {
                    throw .connectionClosed
                }
                let wire: WireFrame
                do throws(ProtocolError) {
                    wire = try WireFrame(channel: .bulk, payload: bulkFrame.encode())
                } catch {
                    throw .protocolViolation(error)
                }
                try await transport.sendFrame(wire)
            },
            onProgress: onProgress
        )
    }

    private func measureRoundTrip() async -> Duration? {
        await productivity.echo.shortestRoundTrip { [weak self] tag in
            await self?.sendControlMessage(.ping(timestampMs: tag))
        }
    }

    func cancelActiveFileTransfer() async {
        if productivity.fileTransferProgress.canCancel {
            await cancelFileSender()
        }
    }

    func cancelFileSender() async {
        let transport = activeTransport
        productivity.echo.stop()
        await fileDropSender.cancel(failure: .cancelledByClient) { bulkFrame throws(NetworkAdapterError) in
            guard let transport else {
                throw .connectionClosed
            }
            let wire: WireFrame
            do throws(ProtocolError) {
                wire = try WireFrame(channel: .bulk, payload: bulkFrame.encode())
            } catch {
                throw .protocolViolation(error)
            }
            try await transport.sendFrame(wire)
        }
    }

    func dismissFileTransferProgress() {
        if !productivity.fileTransferProgress.isActive {
            productivity.fileTransferProgress = .idle
        }
    }

    func forgetSavedFileOfAnotherMac() {
        let isOfThisMac = productivity.fileTransferMac?.publicKeyHex == activeConnectedHostPublicKeyHex
        if productivity.fileTransferProgress.isSaved, !isOfThisMac {
            productivity.fileTransferProgress = .idle
        }
    }

    func handleIncomingFileTransferStatus(_ status: FileTransferStatus) async {
        await fileDropSender.receiveStatus(status)
    }
}
