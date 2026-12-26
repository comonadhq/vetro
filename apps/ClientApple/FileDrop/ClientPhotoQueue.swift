import CoreProtocol
import Foundation

struct ClientPhotoQueue: Equatable {
    enum State: Equatable {
        case waiting
        case loading(Double)
        case sending(Sending)
        case verifying
        case saved
        case unconfirmed
        case notLoaded
        case unsent(UnsentFileReason)
        case failed(FileTransferFailure)

        var isFinished: Bool {
            switch self {
            case .waiting, .loading, .sending, .verifying: false
            case .saved, .unconfirmed, .notLoaded, .unsent, .failed: true
            }
        }

        var canTryAgain: Bool {
            switch self {
            case .waiting, .loading, .sending, .verifying, .saved, .unconfirmed, .failed(.cancelledByClient),
                 .failed(.tooLarge), .unsent(.macTakesLess):
                false
            case .notLoaded, .failed, .unsent:
                true
            }
        }
    }

    struct Sending: Equatable {
        let sentBytes: UInt64
        let totalBytes: UInt64
        var speed: TransferSpeed?

        var fraction: Double {
            Double(sentBytes) / Double(max(1, totalBytes))
        }
    }

    struct Row: Identifiable, Equatable {
        let id: UUID
        var name: String
        var state = State.waiting
    }

    static let maxItems = 20

    var isPickerPresented = false
    var isSheetPresented = false
    private(set) var rows: [Row] = []
    private(set) var macKey: String?
    private(set) var isCancelled = false
    private(set) var ownsProgress = false
    private(set) var run = 0
    private var comesBackAfterCleaning = false

    var isRunning: Bool {
        rows.contains { !$0.state.isFinished }
    }

    var isShown: Bool {
        isPickerPresented || isSheetPresented
    }

    var hasOpenProblem: Bool {
        !isCancelled && rows.contains { row in
            switch row.state {
            case .failed, .notLoaded, .unsent, .unconfirmed: true
            case .waiting, .loading, .sending, .verifying, .saved: false
            }
        }
    }

    var canTryAgain: Bool {
        !isRunning && rows.contains { $0.state.canTryAgain }
    }

    var needsSpace: Bool {
        !isRunning && rows.contains { row in
            if case .unsent(.macNeedsSpace) = row.state { true } else { false }
        }
    }

    var savedCount: Int {
        rows.count { $0.state == .saved }
    }

    func state(of id: Row.ID) -> State? {
        rows.first { $0.id == id }?.state
    }

    func isOpen(_ id: Row.ID) -> Bool {
        state(of: id)?.isFinished == false
    }

    mutating func leaveForCleaning() {
        isSheetPresented = false
        comesBackAfterCleaning = true
    }

    mutating func comeBackAfterCleaning() {
        if comesBackAfterCleaning {
            comesBackAfterCleaning = false
            isSheetPresented = !rows.isEmpty
        }
    }

    mutating func start(_ names: [String], for macKey: String?) -> [Row.ID] {
        self.macKey = macKey
        comesBackAfterCleaning = false
        run += 1
        isCancelled = false
        ownsProgress = true
        rows = names.map { Row(id: UUID(), name: $0) }
        isSheetPresented = true
        return rows.map(\.id)
    }

    mutating func tryAgain() -> [Row.ID] {
        run += 1
        isCancelled = false
        ownsProgress = true
        isSheetPresented = true
        let failed = rows.indices.filter { rows[$0].state.canTryAgain }
        for index in failed {
            rows[index].state = .waiting
        }
        return failed.map { rows[$0].id }
    }

    mutating func change(_ id: Row.ID, to state: State) {
        if let index = rows.firstIndex(where: { $0.id == id }), !rows[index].state.isFinished {
            rows[index].state = state
        }
    }

    mutating func rename(_ id: Row.ID, to name: String) {
        if let index = rows.firstIndex(where: { $0.id == id }) {
            rows[index].name = name
        }
    }

    mutating func cancel() {
        isCancelled = true
        for row in rows where row.state != .verifying {
            change(row.id, to: .failed(.cancelledByClient))
        }
    }

    mutating func endAll(as failure: FileTransferFailure) {
        for row in rows {
            change(row.id, to: row.state == .verifying ? .unconfirmed : .failed(failure))
        }
    }

    mutating func releaseProgress() -> Bool {
        defer { ownsProgress = false }
        return ownsProgress
    }

    mutating func clear() {
        if !isRunning {
            rows = []
            comesBackAfterCleaning = false
        }
    }
}

struct ClientPhotoPart: Equatable {
    let bytesBefore: UInt64
    let bytes: UInt64
    let totalBytes: UInt64
    let isLast: Bool

    func sending(_ sentBytes: UInt64, speed: TransferSpeed? = nil) -> ClientPhotoQueue.State {
        .sending(ClientPhotoQueue.Sending(sentBytes: bytesBefore + sentBytes, totalBytes: totalBytes, speed: speed))
    }
}

extension ClientFileTransferProgress {
    func photoState(of part: ClientPhotoPart) -> ClientPhotoQueue.State {
        switch self {
        case .idle, .preparing: part.sending(0)
        case let .loading(_, fraction): .loading(fraction)
        case let .sending(sending): part.sending(sending.sentBytes, speed: sending.speed)
        case .verifying: part.isLast ? .verifying : part.sending(part.bytes)
        case .saved: part.isLast ? .saved : part.sending(part.bytes)
        case .unconfirmed: part.isLast ? .unconfirmed : .failed(.creditTimeout)
        case let .failed(_, failure): .failed(failure)
        case .unsent(_, .unreadable), .unsent(_, .badName): .notLoaded
        case let .unsent(_, reason): .unsent(reason)
        }
    }
}
