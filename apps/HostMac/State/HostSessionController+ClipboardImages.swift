import CoreProtocol
import Foundation
import NetworkAdapters

struct HostClipboardImages {
    let staging: ClipboardImageStaging
    let receiver: HostFileReceiver
    var transferID: FileTransferID?
}

struct HostClipboardCopy {
    let changeCount: Int
    let generation: UInt64
    let pollEpoch: UInt64
    let sessionID: UUID
    let host: HostSessionArbiter
}

extension HostSessionController {
    func sendHostCopy(_ copy: HostClipboardCopy) async {
        await productivity.clipboardImageSender.cancel()
        let features = await copy.host.negotiatedFeatures(for: copy.sessionID)
        let sendsImages = features?.contains(.clipboardImages) == true
        guard isNewest(copy) else {
            return
        }
        guard hostPasteboard.isReadable else {
            await sendClipboardNotice(.accessDenied, for: copy, isKnown: sendsImages)
            return
        }
        let itemTypes = hostPasteboard.itemTypes
        guard !itemTypes.joined().isEmpty else {
            productivity.clipboardEchoGuard.lookAgain()
            return
        }
        switch HostClipboardChoice(itemTypes: itemTypes, sendsImages: sendsImages) {
        case .nothing:
            return
        case .text:
            await sendHostText(copy, sendsNotices: sendsImages)
        case let .image(type):
            startHostImage(type.identifier, expected: type, copy: copy)
        case .tiff:
            startHostImage(ClipboardTypes.tiff, expected: nil, copy: copy)
        }
    }

    func stopHostClipboardImage(cancelIncoming: Bool = false) {
        let sender = productivity.clipboardImageSender
        let incoming = cancelIncoming ? productivity.clipboardImages?.receiver : nil
        let sessionID = activeSessionID
        Task {
            await sender.cancel()
            if let incoming {
                await incoming.cancelTransfer(sessionID: sessionID, failure: .viewOnly, notifyClient: true)
            }
        }
    }

    func handleClipboardMessage(_ message: ClipboardMessage) async {
        if case let .imageStatus(status) = message {
            await productivity.clipboardImageSender.receive(status)
        }
    }

    func receiver(for frame: BulkFrame, on host: HostSessionArbiter) async -> (HostFileReceiver, BulkFrame) {
        if case let .imageOffer(offer) = frame, let file = try? offer.fileOffer() {
            let images = clipboardImages(on: host)
            await images.staging.expect(offer, handoffGeneration: productivity.clipboardHandoffGeneration)
            if await images.receiver.isIdle {
                productivity.clipboardImages?.transferID = offer.transferID
            }
            return (images.receiver, .offer(file))
        }
        if case .offer = frame {
            return (ensureFileReceiver(on: host), frame)
        }
        if let images = productivity.clipboardImages, images.transferID == frame.transferID {
            return (images.receiver, frame)
        }
        return (ensureFileReceiver(on: host), frame)
    }

    private func clipboardImages(on host: HostSessionArbiter) -> HostClipboardImages {
        if let existing = productivity.clipboardImages {
            return existing
        }
        let staging = ClipboardImageStaging { [weak self] generation, representations in
            guard let self, !self.hostClipboardSyncPausedForMac,
                  self.productivity.clipboardHandoffGeneration == generation,
                  let changeCount = self.hostPasteboard.writeItem(representations) else {
                return false
            }
            self.productivity.clipboardEchoGuard.recordHostWrite(changeCount: changeCount)
            self.stopHostClipboardImage()
            return true
        }
        let images = HostClipboardImages(staging: staging, receiver: makeFileReceiver(staging: staging, on: host))
        productivity.clipboardImages = images
        return images
    }

    private func sendHostText(_ copy: HostClipboardCopy, sendsNotices: Bool) async {
        guard let data = await hostPasteboard.read(ClipboardTypes.text), maySend(copy),
              let text = String(data: data, encoding: .utf8), !text.isEmpty
        else {
            return
        }
        guard text.utf8.count <= ControlMessage.maxClipboardBytes else {
            await sendClipboardNotice(.textTooLarge, for: copy, isKnown: sendsNotices)
            return
        }
        await sendControl(
            .clipboardFromHost(generation: copy.generation, revision: nextClipboardRevision(), text: text),
            sessionID: copy.sessionID,
            on: copy.host
        )
    }

    private func startHostImage(_ type: String, expected: ClipboardImageType?, copy: HostClipboardCopy) {
        productivity.clipboardImageWork.run { [weak self] in
            await self?.sendHostImage(type, expected: expected, copy: copy)
        }
    }

    private func sendHostImage(_ type: String, expected: ClipboardImageType?, copy: HostClipboardCopy) async {
        guard maySend(copy), let data = await hostPasteboard.read(type), maySend(copy) else {
            return
        }
        let result = await productivity.convertPicture(data, expected)
        guard maySend(copy) else {
            return
        }
        switch result {
        case .failure(.notAnImage):
            return
        case .failure(.tooLarge):
            await sendClipboardNotice(.imageTooLarge, for: copy, isKnown: true)
        case let .success(picture):
            await sendHostImage(picture, copy: copy)
        }
    }

    private func sendHostImage(_ picture: ClipboardPicture, copy: HostClipboardCopy) async {
        guard let revision = try? ClipboardRevision(
            generation: copy.generation,
            revision: nextClipboardRevision()
        ) else {
            return
        }
        let host = copy.host
        let sessionID = copy.sessionID
        await productivity.clipboardImageSender.send(picture, copy: revision) { [weak self] frame in
            if case .cancel = frame {} else {
                let paused = await MainActor.run {
                    self?.hostClipboardSyncPausedForMac != false
                        || self?.power.powerControlPort.isScreenLockedForInput() == true
                }
                if paused {
                    if case .imageOffer = frame {} else {
                        let cancel = BulkFrame.cancel(frame.transferID, .cancelledByClient)
                        try? await host.sendFrame(
                            WireFrame(channel: .bulk, payload: cancel.encode()),
                            forSession: sessionID
                        )
                    }
                    throw NetworkAdapterError.connectionClosed
                }
            }
            try await host.sendFrame(WireFrame(channel: .bulk, payload: frame.encode()), forSession: sessionID)
        }
    }

    private func sendClipboardNotice(
        _ notice: ClipboardNotice,
        for copy: HostClipboardCopy,
        isKnown: Bool
    ) async {
        guard isKnown, notice != .accessDenied || productivity.clipboardDenialSessionID != copy.sessionID,
              let revision = try? ClipboardRevision(
                  generation: copy.generation,
                  revision: nextClipboardRevision()
              )
        else {
            return
        }
        if notice == .accessDenied {
            productivity.clipboardDenialSessionID = copy.sessionID
        }
        await sendControl(.clipboard(.notice(revision, notice)), sessionID: copy.sessionID, on: copy.host)
    }

    private func maySend(_ copy: HostClipboardCopy) -> Bool {
        isNewest(copy) && HostClipboardChoice(itemTypes: hostPasteboard.itemTypes, sendsImages: true) != .nothing
    }

    private func isNewest(_ copy: HostClipboardCopy) -> Bool {
        isHosting && activeSessionID == copy.sessionID && activeSessionWelcomeSent
            && productivity.clipboardPollEpoch == copy.pollEpoch
            && productivity.clipboardSyncEnabled && productivity.clipboardGenerationReady
            && productivity.clipboardSyncGeneration == copy.generation
            && productivity.clientActivity == .foreground
            && !hostClipboardSyncPausedForMac && !power.powerControlPort.isScreenLockedForInput()
            && hostPasteboard.changeCount == copy.changeCount
    }

    private func nextClipboardRevision() -> UInt64 {
        let revision = productivity.clipboardNextRevision
        productivity.clipboardNextRevision = revision == UInt64.max ? 1 : revision + 1
        return revision
    }
}
