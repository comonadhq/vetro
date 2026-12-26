import CoreProtocol
import Foundation

enum UnsentFileReason: Equatable, Sendable {
    case unreadable
    case badName
    case macTakesLess
    case macNeedsSpace(missingBytes: UInt64)
}

enum ClientFileTransferProgress: Equatable, Sendable {
    case idle
    case preparing(fileName: String)
    case loading(fileName: String, fraction: Double)
    case sending(ClientFileSending)
    case verifying(transferID: FileTransferID, fileName: String)
    case saved(fileName: String)
    case unconfirmed(fileName: String)
    case failed(fileName: String, failure: FileTransferFailure)
    case unsent(fileName: String, reason: UnsentFileReason)

    var fileName: String? {
        switch self {
        case .idle: nil
        case let .sending(sending): sending.fileName
        case let .preparing(name), let .loading(name, _), let .verifying(_, name), let .saved(name),
             let .unconfirmed(name), let .failed(name, _), let .unsent(name, _): name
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

    var needsSpace: Bool {
        if case .unsent(_, .macNeedsSpace) = self { true } else { false }
    }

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
}

struct ClientFileSending: Equatable, Sendable {
    let transferID: FileTransferID
    let fileName: String
    let sentBytes: UInt64
    let totalBytes: UInt64
    let speed: TransferSpeed?
}
