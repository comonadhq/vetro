import ActivityKit
import Foundation

struct ConnectionActivityUpdate: Equatable {
    let status: ConnectionActivity.ContentState
    let foreground: Bool
    let approvalEnd: ContinuousClock.Instant?

    func content(
        at now: ContinuousClock.Instant = .now,
        date: Date = .now
    ) -> ActivityContent<ConnectionActivity.ContentState> {
        let lifetime = approvalEnd.map { max(0, now.duration(to: $0) / .seconds(1)) } ?? (foreground ? 180 : 60)
        return ActivityContent(state: status, staleDate: date.addingTimeInterval(lifetime))
    }
}

extension WorkspaceStore {
    var activityUpdate: ConnectionActivityUpdate? {
        guard let status = activityStatus else { return nil }
        let card = approvals.inbox.shown
        return ConnectionActivityUpdate(
            status: status,
            foreground: isSceneActive,
            approvalEnd: status == .attention && card?.phase == .asking ? card?.endsAt : nil
        )
    }

    var activityStatus: ConnectionActivity.ContentState? {
        if connectionState.isReconnecting || heldPlace != nil && !connectionState.isConnected { return .reconnecting }
        guard connectionState.isConnected else { return nil }
        if sessionQuestion != nil { return .attention }
        guard isSceneActive, !faceIDLockController.shouldBlockVideoFrames else { return .paused }
        return connectionState.isHostInputEnabled ? .connected : .viewing
    }

    func refreshConnectionActivity() {
        if isSceneActive || !connectionState.isConnected { sessionNotice?.show(nil) }
        connectionActivity?.show(activityUpdate)
    }
}

@MainActor
final class ConnectionActivityController {
    typealias Status = ConnectionActivity.ContentState
    typealias Live = Activity<ConnectionActivity>

    private var activityID: String?
    private var last: ConnectionActivityUpdate?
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

    func show(_ update: ConnectionActivityUpdate?) {
        guard last != update else { return }
        last = update
        renewal?.cancel()
        enqueue(update)
        if let update, update.foreground, update.approvalEnd == nil {
            renewal = Task { [weak self] in
                while await (try? Task.sleep(for: .seconds(120))) != nil {
                    guard let self, !Task.isCancelled else { return }
                    self.enqueue(update)
                }
            }
        }
    }

    private func enqueue(_ update: ConnectionActivityUpdate?) {
        let previous = updates
        updates = Task { [weak self] in
            await previous?.value
            await self?.apply(update)
        }
    }

    private func apply(_ update: ConnectionActivityUpdate?) async {
        guard let update else {
            if let activityID { await Self.finish(activityID) }
            activityID = nil
            return
        }
        let content = update.content()
        if let activityID {
            await Self.update(activityID, content: content)
        } else if update.foreground, ActivityAuthorizationInfo().areActivitiesEnabled {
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
