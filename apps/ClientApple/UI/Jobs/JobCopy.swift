import CoreProtocol
import SwiftUI

extension JobBoard {
    var headline: LocalizedStringResource {
        guard !isLost, let state else {
            return "Vetro Stopped Following"
        }
        return switch state.phase {
        case .running: "Following \(state.app)"
        case .asks where isAnswered: "Following \(state.app)"
        case .asks: "\(state.app) asks"
        case let .ended(end): end.headline(app: state.app)
        }
    }

    func detail(on macName: String) -> String {
        guard !isLost, let state else {
            return String(localized: "The connection to \(macName) ended.")
        }
        let line: String = switch state.phase {
        case let .running(progress): progress.line
        case let .asks(dialog): isAnswered ? "" : dialog.title
        case let .ended(end): end.line(on: macName).map { String(localized: $0) } ?? ""
        }
        return [state.title, line].filter { !$0.isEmpty }.joined(separator: " · ")
    }

    var glyph: KitRowGlyph {
        guard !isLost else {
            return KitRowGlyph(systemImage: "wifi.exclamationmark", tint: .caution)
        }
        return switch state?.phase {
        case .running, nil: KitRowGlyph(systemImage: "eye.fill", tint: .blue)
        case .asks where isAnswered: KitRowGlyph(systemImage: "eye.fill", tint: .blue)
        case .asks: KitRowGlyph(systemImage: "questionmark.bubble.fill", tint: .blue)
        case .ended(.finished), .ended(.windowClosed), .ended(.appQuit):
            KitRowGlyph(systemImage: "macwindow", tint: .gray)
        case .ended: KitRowGlyph(systemImage: "exclamationmark.triangle.fill", tint: .caution)
        }
    }
}

extension JobProgress {
    var line: String {
        switch self {
        case .notShown: String(localized: "The app shows no progress")
        case .working: String(localized: "Working")
        case let .percent(percent): (Double(percent) / 100).formatted(.percent)
        }
    }
}

private extension JobEnd {
    func headline(app: String) -> LocalizedStringResource {
        switch self {
        case .finished: "The Progress Ended"
        case .windowClosed: "The Window Closed"
        case .appQuit: "\(app) Quit"
        case .noWindow: "No Window to Follow"
        case .notAllowedNow, .accessNeeded, .notResponding: "Vetro Cannot Follow"
        }
    }

    func line(on macName: String) -> LocalizedStringResource? {
        switch self {
        case .finished: "Look at \(macName) to see the result."
        case .windowClosed, .appQuit: nil
        case .noWindow: "Open the window on \(macName) first."
        case .notAllowedNow: "\(macName) does not accept control now."
        case .accessNeeded: "Open Vetro on the Mac and allow Accessibility."
        case .notResponding: "\(macName) did not answer."
        }
    }
}

extension DialogOpenReason {
    var line: LocalizedStringResource {
        switch self {
        case .needsMore: "This question needs more than one button."
        case .protectedApp: "Answer this question on the Mac. Vetro does not press its buttons."
        case .notShown: "The Mac hides this question now. It is locked, or it does not accept control."
        case .tooLong: "This question is too long to show here."
        case .keepsChanging: "The text of this question keeps changing. Answer it on the Mac."
        }
    }
}

extension JobAnswerResult {
    func line(nextStep: (InputBlockReason) -> LocalizedStringResource) -> String? {
        switch self {
        case .done: nil
        case .unconfirmed: String(localized: "The Mac got your answer, but its app did not reply. Look at the Mac.")
        case .dialogChanged: String(localized: "The question changed. Nothing was pressed.")
        case .buttonOff: String(localized: "This button is off now. Nothing was pressed.")
        case .notReady: String(localized: "The Mac was not ready. Nothing was pressed.")
        case .failed: String(localized: "The Mac could not press it.")
        case let .inputBlocked(reason):
            [reason.title, nextStep(reason)].map { String(localized: $0) }.joined(separator: " ")
        }
    }
}
