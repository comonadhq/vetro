import CoreProtocol
import Foundation

actor ClipboardImageStaging: DownloadsStaging {
    private struct StagedPicture {
        let offer: ClipboardImageOffer
        let handoffGeneration: UInt64
        var data: Data
    }

    private let write: @MainActor @Sendable (UInt64, [ClipboardRepresentation]) -> Bool
    private var offers: [FileTransferID: (offer: ClipboardImageOffer, handoffGeneration: UInt64)] = [:]
    private var pictures: [URL: StagedPicture] = [:]

    init(write: @escaping @MainActor @Sendable (UInt64, [ClipboardRepresentation]) -> Bool) {
        self.write = write
    }

    func expect(_ offer: ClipboardImageOffer, handoffGeneration: UInt64 = 0) {
        offers = [offer.transferID: (offer, handoffGeneration)]
    }

    func openStaging(for offer: FileOffer, sessionID _: UUID) async throws(DownloadsStagingError) -> URL {
        guard let (image, handoffGeneration) = offers.removeValue(forKey: offer.transferID),
              image.size == offer.size, image.digest == offer.digest,
              let url = URL(string: "vetro-clipboard:\(offer.transferID.rawValue.uuidString)")
        else {
            throw .stagingDirectoryUnavailable
        }
        pictures = [url: StagedPicture(
            offer: image,
            handoffGeneration: handoffGeneration,
            data: Data(capacity: Int(image.size.value))
        )]
        return url
    }

    func append(_ bytes: Data, to staging: URL) async throws(DownloadsStagingError) {
        guard let picture = pictures[staging],
              picture.data.count + bytes.count <= Int(picture.offer.size.value)
        else {
            throw .writeFailed(EFBIG)
        }
        pictures[staging]?.data.append(bytes)
    }

    func commitExclusive(
        attemptToken: UUID,
        staging: URL,
        name: TransferBasename,
        authorityGate: CommitAuthorityGate
    ) async -> DownloadsCommitResult {
        guard let staged = pictures.removeValue(forKey: staging),
              let picture = try? ClipboardPicture(data: staged.data, expected: staged.offer.type),
              picture.width == staged.offer.width, picture.height == staged.offer.height,
              let representations = picture.representations()
        else {
            return .storageFailed
        }
        let write = write
        let handoffGeneration = staged.handoffGeneration
        return await MainActor.run {
            authorityGate.commitIfAuthorized(attemptToken: attemptToken) {
                write(handoffGeneration, representations) ? .committed(savedName: name.value) : .storageFailed
            }
        }
    }

    func discard(staging: URL) async {
        pictures[staging] = nil
    }
}
