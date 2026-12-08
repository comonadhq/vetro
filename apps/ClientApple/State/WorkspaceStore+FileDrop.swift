import CoreProtocol
import Foundation
import NetworkAdapters

extension WorkspaceStore {
    func sendFile(at url: URL) async {
        let rawName = url.lastPathComponent
        guard connectionState.isConnected, let transport = activeTransport else {
            productivity.fileTransferProgress = .failed(fileName: rawName, failure: .disconnected)
            return
        }
        guard isEffectiveInputEnabled else {
            productivity.fileTransferProgress = .failed(fileName: rawName, failure: .viewOnly)
            return
        }
        let token = activeSessionToken
        await fileDropSender.sendFile(
            at: url,
            sendBulk: { [weak self] bulkFrame throws(NetworkAdapterError) in
                let isStillValid = await MainActor.run {
                    guard let self else { return false }
                    return self.activeSessionToken == token && self.connectionState.isConnected
                }
                guard isStillValid else {
                    throw .connectionClosed
                }
                let payload: Data
                let wire: WireFrame
                do throws(ProtocolError) {
                    payload = try bulkFrame.encode()
                    wire = try WireFrame(channel: .bulk, payload: payload)
                } catch {
                    throw .protocolViolation(error)
                }
                try await transport.sendFrame(wire)
            },
            onProgress: { [weak self] progress in
                await MainActor.run {
                    guard let self, self.activeSessionToken == token else {
                        return
                    }
                    self.productivity.fileTransferProgress = progress
                }
            }
        )
    }

    func cancelActiveFileTransfer() async {
        guard productivity.fileTransferProgress.canCancel else {
            return
        }
        let transport = activeTransport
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

    func handleIncomingFileTransferStatus(_ status: FileTransferStatus) async {
        await fileDropSender.receiveStatus(status)
    }
}
