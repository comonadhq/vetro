import ActivityKit
import Foundation

extension WorkspaceStore {
    var activityStatus: ConnectionActivity.ContentState? {
        if connectionState.isReconnecting { return .reconnecting }
        guard connectionState.isConnected else { return nil }
        if approvals.inbox.shown?.phase == .asking || jobs.board.dialog != nil { return .attention }
        guard isSceneActive, !faceIDLockController.shouldBlockVideoFrames else { return .paused }
        return connectionState.isHostInputEnabled ? .connected : .viewing
    }

    func refreshConnectionActivity() {
        if isSceneActive || !connectionState.isConnected { sessionNotice?.show(nil) }
        connectionActivity?.show(activityStatus, foreground: isSceneActive)
    }
}

@MainActor
final class ConnectionActivityController {
    typealias Status = ConnectionActivity.ContentState
    typealias Live = Activity<ConnectionActivity>

    private var activityID: String?
    private var last: Status?
    private var foreground = false
    private var updates: Task<Void, Never>?
    private var renewal: Task<Void, Never>?

    init() {
        let leftovers = Live.activities.map(\.id)
        updates = Task {
            for id in leftovers {
                await Self.finish(id)
            }
        }
    }

    func show(_ status: Status?, foreground: Bool) {
        guard last != status || self.foreground != foreground else { return }
        last = status
        self.foreground = foreground
        renewal?.cancel()
        enqueue(status, foreground: foreground)
        if let status, foreground {
            renewal = Task { [weak self] in
                while await (try? Task.sleep(for: .seconds(120))) != nil {
                    guard let self, !Task.isCancelled else { return }
                    self.enqueue(status, foreground: true)
                }
            }
        }
    }

    private func enqueue(_ status: Status?, foreground: Bool) {
        let previous = updates
        updates = Task { [weak self] in
            await previous?.value
            await self?.apply(status, foreground: foreground)
        }
    }

    private func apply(_ status: Status?, foreground: Bool) async {
        guard let status else {
            if let activityID { await Self.finish(activityID) }
            activityID = nil
            return
        }
        let content = ActivityContent(state: status, staleDate: Date.now.addingTimeInterval(foreground ? 180 : 60))
        if let activityID {
            await Self.update(activityID, content: content)
        } else if foreground, ActivityAuthorizationInfo().areActivitiesEnabled {
            do {
                let activity = try Live.request(attributes: ConnectionActivity(started: .now), content: content)
                activityID = activity.id
            } catch {
                return
            }
        }
    }

    @concurrent
    private static func finish(_ id: String) async {
        await Live.activities.first(where: { $0.id == id })?.end(nil, dismissalPolicy: .immediate)
    }

    @concurrent
    private static func update(_ id: String, content: ActivityContent<Status>) async {
        guard let activity = Live.activities.first(where: { $0.id == id }) else { return }
        switch activity.activityState {
        case .active, .stale: await activity.update(content)
        default: break
        }
    }
}
