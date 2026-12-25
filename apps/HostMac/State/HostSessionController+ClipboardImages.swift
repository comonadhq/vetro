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

    func stopHostClipboardImage() {
        let sender = productivity.clipboardImageSender
        Task { await sender.cancel() }
    }

    func handleClipboardMessage(_ message: ClipboardMessage) async {
        if case let .imageStatus(status) = message {
            await productivity.clipboardImageSender.receive(status)
        }
    }

    func receiver(for frame: BulkFrame, on host: HostSessionArbiter) async -> (HostFileReceiver, BulkFrame) {
        if case let .imageOffer(offer) = frame, let file = try? offer.fileOffer() {
            let images = clipboardImages(on: host)
            await images.staging.expect(offer)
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
        let staging = ClipboardImageStaging { [weak self] representations in
            guard let self, let changeCount = self.hostPasteboard.writeItem(representations) else {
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
        productivity.clipboardImageTask?.cancel()
        productivity.clipboardImageTask = Task { @MainActor [weak self] in
            guard let result = await self?.hostPicture(type, expected: expected, copy: copy),
                  let self, !Task.isCancelled, self.maySend(copy)
            else {
                return
            }
            switch result {
            case .failure(.notAnImage):
                return
            case .failure(.tooLarge):
                await self.sendClipboardNotice(.imageTooLarge, for: copy, isKnown: true)
            case let .success(picture):
                await self.sendHostImage(picture, copy: copy)
            }
        }
    }

    private func hostPicture(
        _ type: String,
        expected: ClipboardImageType?,
        copy: HostClipboardCopy
    ) async -> ClipboardPictureResult? {
        let earlier = productivity.clipboardPictureTask
        let picture = Task { @MainActor [weak self] () -> ClipboardPictureResult? in
            await earlier?.value
            guard let self, self.maySend(copy),
                  let data = await self.hostPasteboard.read(type), self.maySend(copy)
            else {
                return nil
            }
            return await self.productivity.convertPicture(data, expected)
        }
        productivity.clipboardPictureTask = Task { _ = await picture.value }
        return await picture.value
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
        await productivity.clipboardImageSender.send(picture, copy: revision) { frame in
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
            && hostPasteboard.changeCount == copy.changeCount
    }

    private func nextClipboardRevision() -> UInt64 {
        let revision = productivity.clipboardNextRevision
        productivity.clipboardNextRevision = revision == UInt64.max ? 1 : revision + 1
        return revision
    }
}
