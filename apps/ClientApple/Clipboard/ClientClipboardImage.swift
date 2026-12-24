import CoreProtocol
import CryptoKit
import Foundation
import ImageIO

struct ClientImageShape: Equatable, Sendable {
    let type: ClipboardImageType
    let width: UInt32
    let height: UInt32

    init?(_ data: Data, type: ClipboardImageType) {
        guard ClipboardImageType(startOf: data) == type else {
            return nil
        }
        let source = CGImageSourceCreateWithData(data as CFData, nil)
        let options = [kCGImageSourceShouldCache: false] as CFDictionary
        guard let source, CGImageSourceGetType(source) as String? == type.identifier,
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, options) as? [CFString: Any],
              let width = properties[kCGImagePropertyPixelWidth] as? UInt32,
              let height = properties[kCGImagePropertyPixelHeight] as? UInt32
        else {
            return nil
        }
        self.type = type
        self.width = width
        self.height = height
    }

    func offer(for file: FileOffer) throws(ProtocolError) -> ClipboardImageOffer {
        try ClipboardImageOffer(
            transferID: file.transferID,
            copy: nil,
            type: type,
            width: width,
            height: height,
            size: file.size,
            digest: file.digest
        )
    }
}

struct IncomingClipboardImage {
    private var ledger = FileReceiveLedger()
    private var offer: ClipboardImageOffer?
    private var data = Data()

    enum Step: Equatable {
        case answer(FileTransferStatus)
        case write(ClipboardImageOffer, Data)
        case none
    }

    mutating func receive(_ frame: BulkFrame, sessionID: UUID, isWanted: Bool) -> Step {
        let step: FileReceiveStep
        if case let .imageOffer(next) = frame {
            guard isWanted, let file = try? next.fileOffer() else {
                return .answer(.failed(next.transferID, .cancelledByClient))
            }
            step = ledger.apply(.offer(file), authority: .interactive(sessionID: sessionID))
            if case .openStaging = step {
                offer = next
                data = Data()
            }
        } else {
            guard offer?.transferID == frame.transferID else {
                return .none
            }
            step = ledger.apply(frame, authority: .interactive(sessionID: sessionID))
        }
        return finish(step)
    }

    private mutating func finish(_ step: FileReceiveStep) -> Step {
        switch step {
        case let .openStaging(_, grant):
            return .answer(grant)
        case let .append(chunk, grant):
            data.append(chunk.bytes)
            return grant.map(Step.answer) ?? .none
        case let .verifyAndCommit(file):
            defer { self = Self() }
            guard let offer, Data(SHA256.hash(data: data)) == offer.digest.bytes,
                  let shape = ClientImageShape(data, type: offer.type),
                  shape.width == offer.width, shape.height == offer.height
            else {
                return .answer(.failed(file.transferID, .integrity))
            }
            return .write(offer, data)
        case let .abort(id, failure):
            if id == offer?.transferID {
                self = Self()
            }
            return failure == .cancelledByClient ? .none : .answer(.failed(id, failure))
        case .ignore:
            return .none
        }
    }
}
