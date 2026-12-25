import CoreProtocol
import Foundation

enum OpenAppsPage: Equatable {
    case olderMac
    case blocked(FunctionBlock)
    case loading
    case refused(CareActionStatus)
    case list

    var asksTheMac: Bool {
        switch self {
        case .olderMac, .blocked: false
        case .loading, .refused, .list: true
        }
    }
}

struct ClientOpenAppsState: Equatable {
    enum RowState: Equatable, Sendable {
        case open
        case closing
        case closed
        case stillOpen
        case noAnswer
    }

    struct Row: Equatable, Identifiable, Sendable {
        var app: OpenApp
        var state = RowState.open

        var id: Int32 {
            app.processID
        }
    }

    var listID: UUID?
    var refusal: CareActionStatus?
    var rows: [Row] = []
    var quits: [UUID: Int32] = [:]

    mutating func receive(_ list: OpenAppList) {
        refusal = nil
        var open = list.apps
        for index in rows.indices {
            if let found = open.firstIndex(where: { $0.processID == rows[index].id }) {
                rows[index].app = open.remove(at: found)
                rows[index].state = rows[index].state == .closed ? .open : rows[index].state
            } else if rows[index].state != .closing {
                rows[index].state = .closed
            }
        }
        rows += open.map { Row(app: $0) }
    }

    mutating func set(_ state: RowState, for processID: Int32) {
        if let index = rows.firstIndex(where: { $0.id == processID }) {
            rows[index].state = state
        }
    }
}

extension WorkspaceStore {
    var openApps: ClientOpenAppsState {
        productivity.openApps
    }

    var openAppsPage: OpenAppsPage {
        guard isCleanupKnownToMac else {
            return .olderMac
        }
        if let block = FunctionNeed.openMac.block(functionFacts, nil) {
            return .blocked(block)
        }
        guard openApps.rows.isEmpty else {
            return .list
        }
        return openApps.refusal.map(OpenAppsPage.refused) ?? .loading
    }

    private var canControlOpenApps: Bool {
        canControlHostCare && !isMacLocked
    }

    func requestOpenApps() async {
        guard canControlOpenApps, isCleanupKnownToMac, isResourceSheetPresented else {
            return
        }
        let id = UUID()
        productivity.openApps.listID = id
        await sendControlMessage(
            .openApps(.list(requestID: id)),
            while: { [weak self] in self?.openApps.listID == id && self?.canControlOpenApps == true }
        )
    }

    func quitOpenApp(_ processID: Int32) async {
        guard canControlOpenApps, openApps.rows.contains(where: { $0.id == processID && $0.state != .closing }) else {
            return
        }
        let id = UUID()
        productivity.openApps.quits[id] = processID
        productivity.openApps.set(.closing, for: processID)
        let didSend = await sendControlMessage(
            .openApps(.quit(requestID: id, processID: processID)),
            while: { [weak self] in self?.openApps.quits[id] != nil && self?.canControlOpenApps == true }
        )
        if didSend {
            try? await Task.sleep(for: productivityConfig.quitAnswerLimit)
        }
        endQuit(id, as: .noAnswer)
    }

    func forgetOpenApps() {
        productivity.openApps = ClientOpenAppsState()
    }

    func handleIncomingOpenApps(_ message: OpenAppsMessage) {
        switch message {
        case let .apps(requestID, list) where requestID == openApps.listID:
            productivity.openApps.receive(list)
        case let .quitResult(requestID, outcome):
            switch outcome {
            case .quit, .notInTheList: endQuit(requestID, as: .closed)
            case .stillOpen, .cannotQuit: endQuit(requestID, as: .stillOpen)
            }
        case let .refused(requestID, status) where requestID == openApps.listID:
            productivity.openApps.refusal = status
        case let .refused(requestID, _):
            endQuit(requestID, as: .noAnswer)
        case .list, .apps, .quit:
            break
        }
    }

    private func endQuit(_ id: UUID, as state: ClientOpenAppsState.RowState) {
        if let processID = productivity.openApps.quits.removeValue(forKey: id) {
            productivity.openApps.set(state, for: processID)
        }
    }
}
