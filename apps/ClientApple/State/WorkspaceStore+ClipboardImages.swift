import CoreProtocol
import Foundation
import NetworkAdapters

extension WorkspaceStore {
    var isImageClipboardKnownToMac: Bool {
        negotiatedProtocolFeatures?.contains(.clipboardImages) == true
    }

    nonisolated static var transferFolders: URL {
        FileManager.default.temporaryDirectory.appending(path: "vetro-transfers", directoryHint: .isDirectory)
    }

    var offersClipboardImageAsFile: Bool {
        if case .imageTooLarge = clipboardPushStatus { true } else { false }
    }

    var clipboardFolder: URL {
        productivity.transferFolder.appending(path: "clipboard", directoryHint: .isDirectory)
    }

    func pushClipboardImage(_ type: ClipboardImageType) async {
        guard isImageClipboardKnownToMac else {
            productivity.clipboardPushStatus = .macTooOld
            return
        }
        guard !productivity.photos.isRunning, !productivity.fileTransferProgress.isActive else {
            productivity.clipboardPushStatus = .busy
            return
        }
        productivity.isClipboardImageOnItsWay = true
        productivity.sentCopyCount = clientPasteboard.changeCount
        defer { productivity.isClipboardImageOnItsWay = false }
        let requestID = UUID()
        let token = activeSessionToken
        let handoffGeneration = productivity.clipboardHandoffGeneration
        productivity.clipboardPushStatus = .sending(requestID: requestID)
        try? FileManager.default.removeItem(at: clipboardFolder)
        let folder = clipboardFolder.appending(path: requestID.uuidString)
        guard let url = try? await clientPasteboard.copyImage(type, into: folder),
              let data = try? Data(contentsOf: url, options: .mappedIfSafe),
              let shape = ClientImageShape(data, type: type)
        else {
            endClipboardPush(requestID, as: .empty)
            return
        }
        guard data.count <= ClipboardImageLimits.maxBytes,
              UInt64(shape.width) * UInt64(shape.height) <= ClipboardImageLimits.maxPixels
        else {
            endClipboardPush(requestID, as: .imageTooLarge(url))
            return
        }
        guard activeSessionToken == token, connectionState.isConnected else {
            endClipboardPush(requestID, as: .idle)
            return
        }
        guard productivity.clipboardHandoffGeneration == handoffGeneration, !needsActionOnMac, !isMacLocked else {
            endClipboardPush(requestID, as: isMacLocked ? .macIsLocked : .idle)
            return
        }
        guard isEffectiveInputEnabled else {
            endClipboardPush(requestID, as: .blockedViewOnly)
            return
        }
        await sendClipboardImage(
            at: url,
            shape: shape,
            requestID: requestID,
            session: token,
            handoffGeneration: handoffGeneration
        )
    }

    func sendLargeClipboardImageAsFile() async {
        guard case let .imageTooLarge(url) = clipboardPushStatus else {
            return
        }
        productivity.clipboardPushStatus = .idle
        await sendFile(at: url)
        try? FileManager.default.removeItem(at: url.deletingLastPathComponent())
    }

    func handleIncomingBulk(_ frame: BulkFrame, token: UUID) async {
        var isWanted = true
        if case let .imageOffer(offer) = frame {
            isWanted = accepts(offer)
            productivity.phoneCopyCount = clientPasteboard.changeCount
        }
        switch productivity.incomingImage.receive(frame, sessionID: token, isWanted: isWanted) {
        case let .answer(status):
            await sendControlMessage(.clipboard(.imageStatus(status)))
        case let .write(offer, data):
            guard accepts(offer), let copy = offer.copy else {
                return
            }
            productivity.lastAppliedHostClipboardRevision = copy.revision
            productivity.hostClipboardNotice = nil
            guard clientPasteboard.changeCount == productivity.phoneCopyCount else {
                await sendControlMessage(.clipboard(.imageStatus(.failed(offer.transferID, .cancelledByClient))))
                return
            }
            clientPasteboard.writeImage(data, type: offer.type)
            let saved = FileTransferStatus.saved(offer.transferID, savedName: "image.\(offer.type.fileExtension)")
            await sendControlMessage(.clipboard(.imageStatus(saved)))
        case .none:
            break
        }
    }

    func handleIncomingClipboard(_ message: ClipboardMessage) {
        guard case let .notice(copy, notice) = message, accepts(copy) else {
            return
        }
        productivity.lastAppliedHostClipboardRevision = copy.revision
        productivity.hostClipboardNotice = notice.message
    }

    func endClipboardImagesWithSession() {
        productivity.incomingImage = IncomingClipboardImage()
        productivity.hostClipboardNotice = nil
        try? FileManager.default.removeItem(at: clipboardFolder)
    }

    func clearClipboardPush() {
        if case .imageTooLarge = productivity.clipboardPushStatus {
            try? FileManager.default.removeItem(at: clipboardFolder)
        }
        productivity.clipboardPushStatus = .idle
    }

    static func deleteOldTransferFiles() {
        try? FileManager.default.removeItem(at: transferFolders)
    }

    func dismissHostClipboardNotice() {
        productivity.hostClipboardNotice = nil
    }

    private func accepts(_ offer: ClipboardImageOffer) -> Bool {
        offer.copy.map(accepts) == true
    }

    private func accepts(_ copy: ClipboardRevision) -> Bool {
        guard !needsActionOnMac, !isMacLocked else { return false }
        let decision = currentClipboardPolicy.receiveHostClipboard(
            generation: copy.generation,
            revision: copy.revision,
            text: "",
            expectedGeneration: productivity.activeClipboardSyncGeneration,
            lastAppliedRevision: productivity.lastAppliedHostClipboardRevision
        )
        if case .apply = decision { return true }
        return false
    }

    private func sendClipboardImage(
        at url: URL,
        shape: ClientImageShape,
        requestID: UUID,
        session token: UUID,
        handoffGeneration: UInt64
    ) async {
        guard let transport = activeTransport else {
            endClipboardPush(requestID, as: .idle)
            return
        }
        await sendBulkFile(
            at: url,
            makeOffer: { try .imageOffer(shape.offer(for: $0)) },
            session: token,
            transport: transport,
            isAllowed: { [weak self] in
                self?.productivity.clipboardHandoffGeneration == handoffGeneration
                    && self?.needsActionOnMac != true && self?.isMacLocked != true
            },
            onProgress: { [weak self] progress in
                await MainActor.run {
                    switch progress {
                    case .idle, .preparing, .loading, .sending, .verifying: break
                    case .saved: self?.endClipboardPush(requestID, as: .applied)
                    case .failed(_, .viewOnly): self?.endClipboardPush(requestID, as: .blockedViewOnly)
                    case .failed(_, .screenLocked): self?.endClipboardPush(requestID, as: .macIsLocked)
                    case .failed(_, .busy): self?.endClipboardPush(requestID, as: .busy)
                    case .failed, .unconfirmed, .unsent: self?.endClipboardPush(requestID, as: .imageRefused)
                    }
                }
            }
        )
    }

    private func endClipboardPush(_ requestID: UUID, as status: ClientClipboardPushStatus) {
        if case .imageTooLarge = status {} else {
            try? FileManager.default.removeItem(at: clipboardFolder.appending(path: requestID.uuidString))
        }
        if productivity.clipboardPushStatus == .sending(requestID: requestID) {
            productivity.clipboardPushStatus = status
        }
    }
}
