import CoreProtocol
import Foundation
import Observation

enum SessionEvent: String, Codable, Sendable {
    case connected, disconnected, alert, requested, approved, denied, expired, withdrawn, changed, failed
    case question, jobFinished, jobEnded, needsMac, promptClosed

    init(_ result: ApprovalEnd) {
        self = switch result {
        case .done: .approved
        case .denied: .denied
        case .expired: .expired
        case .withdrawn: .withdrawn
        case .changed: .changed
        case .failed: .failed
        }
    }

    var title: LocalizedStringResource {
        switch self {
        case .connected: "Session started"
        case .disconnected: "Session ended"
        case .alert: "Approval alert"
        case .requested: "Approval requested"
        case .approved: "Approved"
        case .denied: "Denied"
        case .expired: "Request expired"
        case .withdrawn: "Request withdrawn"
        case .changed: "Request changed"
        case .failed: "Request failed"
        case .needsMac: "Action needed on the Mac"
        case .promptClosed: "Mac prompt closed"
        case .question: "A window needs your answer"
        case .jobFinished: "Task finished"
        case .jobEnded: "Stopped following the window"
        }
    }

    var titleWithNoEnd: LocalizedStringResource {
        switch self {
        case .requested: "Request ended with no result"
        case .question: "A window asked a question"
        case .needsMac: "Action was needed on the Mac"
        case .connected, .disconnected, .alert, .approved, .denied, .expired, .withdrawn, .changed, .failed,
             .jobFinished, .jobEnded, .promptClosed: title
        }
    }

    var asks: Bool {
        switch self {
        case .alert, .requested, .question, .needsMac: true
        case .connected, .disconnected, .approved, .denied, .expired, .withdrawn, .changed, .failed,
             .jobFinished, .jobEnded, .promptClosed: false
        }
    }

    var icon: String {
        switch self {
        case .connected: "display"
        case .disconnected: "rectangle.portrait.and.arrow.right"
        case .alert: "bell.fill"
        case .requested: "checkmark.shield"
        case .approved, .jobFinished: "checkmark.circle.fill"
        case .denied: "xmark.circle.fill"
        case .expired: "clock"
        case .withdrawn, .jobEnded: "minus.circle"
        case .changed: "arrow.triangle.2.circlepath"
        case .failed: "exclamationmark.triangle.fill"
        case .needsMac: "hand.raised.fill"
        case .promptClosed: "display"
        case .question: "questionmark.bubble.fill"
        }
    }
}

struct MacHandoff {
    private(set) var id: UUID?

    mutating func update(block: InputBlockReason?, prompt: MacPrompt?) -> SessionEvent? {
        guard block != .screenLocked else {
            id = nil
            return nil
        }
        if block == .passwordField || prompt?.pausesHostClipboardSync == true {
            guard id == nil else { return nil }
            id = UUID()
            return .needsMac
        }
        guard id != nil else { return nil }
        id = nil
        return .promptClosed
    }
}

struct HistoryEntry: Codable, Identifiable, Equatable {
    let id: UUID
    let event: SessionEvent
    let reference: UUID?
    let peer: String?
    let date: Date
    let endsAt: Date?
    var unread: Bool
}

@MainActor
@Observable
final class NotificationHistory {
    static let capacity = 100
    private static let key = "uk.co.comonad.vetro.notificationHistory.v1"
    private static let clearedKey = key + ".clearedAt"

    private let defaults: UserDefaults?
    private var clearedAt: Date?
    private(set) var entries: [HistoryEntry] = []

    init(defaults: UserDefaults? = nil) {
        self.defaults = defaults
        clearedAt = defaults?.object(forKey: Self.clearedKey) as? Date
        if let data = defaults?.data(forKey: Self.key),
           let saved = try? JSONDecoder().decode([HistoryEntry].self, from: data) {
            entries = Array(saved.prefix(Self.capacity))
        }
    }

    var hasUnread: Bool { entries.contains(where: \.unread) }

    @discardableResult
    func record(
        _ event: SessionEvent,
        of peer: String?,
        reference: UUID? = nil,
        at date: Date = .now,
        until endsAt: Date? = nil
    ) -> Bool {
        if event == .alert, let clearedAt, date <= clearedAt { return false }
        if let reference, entries.contains(where: { $0.reference == reference && $0.event == event }) {
            return false
        }
        let unread = event != .connected && event != .disconnected && event != .promptClosed
        let entry = HistoryEntry(
            id: UUID(),
            event: event,
            reference: reference,
            peer: peer ?? reference.flatMap(knownPeer),
            date: date,
            endsAt: endsAt,
            unread: unread
        )
        entries.insert(entry, at: entries.firstIndex(where: { $0.date <= date }) ?? entries.endIndex)
        if entries.count > Self.capacity { entries.removeLast() }
        persist()
        return entries.contains { $0.id == entry.id }
    }

    func recordApproval(_ message: ControlMessage, of peer: String?) {
        switch message {
        case let .approvalRequest(request): record(.requested, of: peer, reference: request.id)
        case let .approvalEnded(id, end): record(SessionEvent(end), of: peer, reference: id)
        default: break
        }
    }

    func recordJob(_ state: JobState, of peer: String?) {
        switch state.phase {
        case .running: break
        case let .asks(dialog): record(.question, of: peer, reference: dialog.id)
        case let .ended(reason): record(reason == .finished ? .jobFinished : .jobEnded, of: peer, reference: state.id)
        }
    }

    func markRead() {
        guard hasUnread else { return }
        for index in entries.indices { entries[index].unread = false }
        persist()
    }

    func forget(_ peer: String) {
        entries.removeAll { $0.peer == peer || $0.peer == nil }
        persist()
    }

    func clear() {
        clearedAt = .now
        defaults?.set(clearedAt, forKey: Self.clearedKey)
        entries.removeAll()
        defaults?.removeObject(forKey: Self.key)
    }

    private func knownPeer(of reference: UUID) -> String? {
        entries.first { $0.reference == reference && $0.peer != nil }?.peer
    }

    private func persist() {
        guard let defaults, let data = try? JSONEncoder().encode(entries) else { return }
        defaults.set(data, forKey: Self.key)
    }
}
