import CoreProtocol
import Foundation

actor ClipboardImageStaging: DownloadsStaging {
    private let write: @MainActor @Sendable ([ClipboardRepresentation]) -> Bool
    private var offers: [FileTransferID: ClipboardImageOffer] = [:]
    private var pictures: [URL: (offer: ClipboardImageOffer, data: Data)] = [:]

    init(write: @escaping @MainActor @Sendable ([ClipboardRepresentation]) -> Bool) {
        self.write = write
    }

    func expect(_ offer: ClipboardImageOffer) {
        offers = [offer.transferID: offer]
    }

    func openStaging(for offer: FileOffer, sessionID _: UUID) async throws(DownloadsStagingError) -> URL {
        guard let image = offers.removeValue(forKey: offer.transferID),
              image.size == offer.size, image.digest == offer.digest,
              let url = URL(string: "vetro-clipboard:\(offer.transferID.rawValue.uuidString)")
        else {
            throw .stagingDirectoryUnavailable
        }
        pictures = [url: (image, Data(capacity: Int(image.size.value)))]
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
        guard let (offer, data) = pictures.removeValue(forKey: staging),
              let picture = try? ClipboardPicture(data: data, expected: offer.type),
              picture.width == offer.width, picture.height == offer.height,
              let representations = picture.representations()
        else {
            return .storageFailed
        }
        let write = write
        return await MainActor.run {
            authorityGate.commitIfAuthorized(attemptToken: attemptToken) {
                write(representations) ? .committed(savedName: name.value) : .storageFailed
            }
        }
    }

    func discard(staging: URL) async {
        pictures[staging] = nil
    }
}
