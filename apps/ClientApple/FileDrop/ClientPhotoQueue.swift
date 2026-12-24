import CoreProtocol
import Foundation

struct ClientPhotoQueue: Equatable {
    enum State: Equatable {
        case waiting
        case loading(Double)
        case sending(Double)
        case verifying
        case saved
        case unconfirmed
        case notLoaded
        case failed(FileTransferFailure)

        var isFinished: Bool {
            switch self {
            case .waiting, .loading, .sending, .verifying: false
            case .saved, .unconfirmed, .notLoaded, .failed: true
            }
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
    private(set) var isCancelled = false
    private(set) var ownsProgress = false

    var isRunning: Bool {
        rows.contains { !$0.state.isFinished }
    }

    var isShown: Bool {
        isPickerPresented || isSheetPresented
    }

    var hasOpenProblem: Bool {
        !isCancelled && rows.contains { row in
            switch row.state {
            case .failed, .notLoaded, .unconfirmed: true
            case .waiting, .loading, .sending, .verifying, .saved: false
            }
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

    mutating func start(_ names: [String]) -> [Row.ID] {
        isCancelled = false
        ownsProgress = true
        rows = names.map { Row(id: UUID(), name: $0) }
        isSheetPresented = true
        return rows.map(\.id)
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
        }
    }
}

extension ClientFileTransferProgress {
    func photoState(part: Int, of parts: Int) -> ClientPhotoQueue.State {
        let share = 1 / Double(parts)
        let done = Double(part) * share
        switch self {
        case .idle, .preparing: return .sending(done)
        case let .loading(_, fraction): return .loading(fraction)
        case let .sending(_, _, sent, total): return .sending(done + share * Double(sent) / Double(max(1, total)))
        case .verifying: return part + 1 == parts ? .verifying : .sending(done + share)
        case .saved: return part + 1 == parts ? .saved : .sending(done + share)
        case .unconfirmed: return part + 1 == parts ? .unconfirmed : .failed(.creditTimeout)
        case let .failed(_, failure): return .failed(failure)
        case .unsent: return .notLoaded
        }
    }
}
