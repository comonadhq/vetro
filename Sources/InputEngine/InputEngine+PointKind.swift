import CoreProtocol
import Foundation

public struct PointPlace: Sendable {
    public let point: GlobalPointerPoint
    public let shownWindowOwner: Int32?
    public let isShown: @Sendable () -> Bool
}

public extension InputEngine {
    func forgetLastClick(sessionID: UUID) {
        if activeSessionID == sessionID {
            clickCounter.forget()
        }
    }

    func place(of question: PointQuestion, sessionID: UUID) -> PointPlace? {
        guard activeSessionID == sessionID,
              let geometry = try? readySurface(revision: question.surfaceRevision, sessionID: sessionID)
        else {
            return nil
        }
        switch geometry {
        case let .display(_, _, bounds):
            let point = bounds.point(normalizedX: question.normalizedX, normalizedY: question.normalizedY)
            return PointPlace(point: GlobalPointerPoint(x: point.x, y: point.y), shownWindowOwner: nil) { true }
        case let .window(window):
            guard let point = window.point(normalizedX: question.normalizedX, normalizedY: question.normalizedY)
            else {
                return nil
            }
            let checker = liveWindowChecker
            return PointPlace(point: point, shownWindowOwner: window.identity.ownerPID) {
                checker.map { $0.validateWindow(window, target: .pointer(point)) == .valid } ?? true
            }
        }
    }
}
