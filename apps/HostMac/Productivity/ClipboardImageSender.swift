import CoreProtocol
import CryptoKit
import Foundation

actor ClipboardImageSender {
    typealias BulkSender = @Sendable (BulkFrame) async throws -> Void

    private struct Active {
        let id: FileTransferID
        let sendBulk: BulkSender
        var credit: UInt64 = 0
        var hasEnded = false
        var isLate = false
        var waiter: CheckedContinuation<Void, Never>?
    }

    private let answerLimit: Duration
    private var active: Active?

    init(answerLimit: Duration = .seconds(15)) {
        self.answerLimit = answerLimit
    }

    func send(_ picture: ClipboardPicture, copy: ClipboardRevision, sendBulk: @escaping BulkSender) async {
        await cancel()
        guard let offer = try? Self.offer(for: picture, copy: copy) else {
            return
        }
        let id = offer.transferID
        active = Active(id: id, sendBulk: sendBulk)
        defer {
            if active?.id == id {
                active = nil
            }
        }
        do {
            try await sendBulk(.imageOffer(offer))
            var offset: UInt64 = 0
            while offset < offer.size.value {
                guard let limit = await credit(above: offset, id: id) else {
                    if active?.id == id, active?.isLate == true {
                        try await sendBulk(.cancel(id, .creditTimeout))
                    }
                    return
                }
                let count = min(UInt64(FileChunk.maxBytes), min(limit, offer.size.value) - offset)
                let start = picture.data.startIndex + Int(offset)
                let bytes = picture.data[start ..< start + Int(count)]
                try await sendBulk(.chunk(FileChunk(transferID: id, offset: offset, bytes: Data(bytes))))
                offset += count
            }
            try await sendBulk(.complete(id))
        } catch {
            return
        }
    }

    func receive(_ status: FileTransferStatus) {
        guard var current = active else {
            return
        }
        switch status {
        case let .credit(id, limit) where id == current.id:
            current.credit = max(current.credit, limit)
        case let .saved(id, _) where id == current.id, let .failed(id, _) where id == current.id:
            current.hasEnded = true
        default:
            return
        }
        active = current
        wake()
    }

    func cancel() async {
        guard let current = active, !current.hasEnded else {
            return
        }
        active?.hasEnded = true
        wake()
        try? await current.sendBulk(.cancel(current.id, .cancelledByClient))
    }

    private func credit(above offset: UInt64, id: FileTransferID) async -> UInt64? {
        while let current = active, current.id == id, !current.hasEnded, !current.isLate {
            if current.credit > offset {
                return current.credit
            }
            let limit = answerLimit
            let timer = Task {
                try? await Task.sleep(for: limit)
                if !Task.isCancelled {
                    expire(id)
                }
            }
            await withCheckedContinuation { active?.waiter = $0 }
            timer.cancel()
        }
        return nil
    }

    private func expire(_ id: FileTransferID) {
        if active?.id == id {
            active?.isLate = true
            wake()
        }
    }

    private func wake() {
        active?.waiter?.resume()
        active?.waiter = nil
    }

    private static func offer(
        for picture: ClipboardPicture,
        copy: ClipboardRevision
    ) throws -> ClipboardImageOffer {
        try ClipboardImageOffer(
            transferID: FileTransferID(UUID()),
            copy: copy,
            type: picture.type,
            width: picture.width,
            height: picture.height,
            size: FileByteCount(UInt64(picture.data.count)),
            digest: FileSHA256Digest(Data(SHA256.hash(data: picture.data)))
        )
    }
}
