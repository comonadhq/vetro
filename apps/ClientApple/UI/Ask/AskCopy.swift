import CoreProtocol
import SwiftUI

extension AskEnd {
    var title: LocalizedStringResource {
        switch self {
        case .forYourFinger: "This Step Is for Your Finger"
        case .alreadySet: "Already Done"
        case .turnedOff: "Ask Is Off"
        case .modelNotOnThisMac, .modelTurnedOff, .modelNotReady, .otherLanguage: "Use the Exact Name"
        case .fingerTookOver, .lost: "Ask Stopped"
        case .unconfirmed: "Look at the Mac"
        case .otherRequestOpen: "Another Request Waits"
        default: "No Step"
        }
    }

    func sentence(on macName: String, nextStep: (InputBlockReason) -> LocalizedStringResource) -> String {
        if case let .blocked(reason) = self {
            return [reason.title, nextStep(reason)].map { String(localized: $0) }.joined(separator: " ")
        }
        return String(localized: modelSentence ?? searchSentence(on: macName) ?? stepSentence(on: macName))
    }

    private var modelSentence: LocalizedStringResource? {
        switch self {
        case .modelNotOnThisMac: "The AI of Apple does not run on this Mac. Ask still finds exact names."
        case .modelTurnedOff: "Turn on Apple Intelligence on the Mac for free sentences. Ask still finds exact names."
        case .modelNotReady: "The AI of Apple is not ready on the Mac. Ask still finds exact names."
        case .otherLanguage: "The AI of Apple does not know this language. Ask still finds exact names."
        case .modelRefused: "The model did not answer. Use the exact name of the control."
        default: nil
        }
    }

    private func searchSentence(on macName: String) -> LocalizedStringResource? {
        switch self {
        case .nothingFound: "Vetro found no control for this. Use a name that you see in the picture."
        case .unclear: "Say what to press, for example: press Save."
        case .turnedOff: "Turn it on in Vetro on the Mac, under Ask."
        case .protectedApp:
            "Ask never works in System Settings and in the terminals and password apps that Vetro knows."
        case .noWindow: "Open a window on \(macName) first."
        case .notInPicture: "The control is not in the picture. Move the window or choose its display."
        default: nil
        }
    }

    private func stepSentence(on macName: String) -> LocalizedStringResource {
        switch self {
        case .done: "Look at the picture to see what changed."
        case .unconfirmed: "The app did not reply, so \(macName) does not know if the step happened."
        case .otherRequestOpen: "Answer the open request first. Then ask again."
        case .denied, .stopped: "Nothing happened on \(macName)."
        case .changed: "The screen changed, so \(macName) did nothing. Ask again."
        case .alreadySet: "The switch already has this position."
        case .fingerTookOver: "You used the Mac yourself."
        case .lost: "Vetro lost its contact with \(macName) before a step. Ask again."
        default: "\(macName) could not do this step."
        }
    }
}

extension ClientAsk {
    var title: LocalizedStringResource {
        if isGuidance, fingerStep != nil { return "Highlighted on the Mac" }
        if nextStep != nil { return "Next Step" }
        if problem != nil {
            return "Ask Did Not Start"
        }
        if case let .ended(end) = state {
            return end.title
        }
        return "Looking at the Screen"
    }

    static let fingerReason: LocalizedStringResource =
        "Vetro does only steps that it knows. For the others, it shows you the place."

    func sentence(
        touchesPicture: Bool,
        nextStep: (InputBlockReason) -> LocalizedStringResource
    ) -> String {
        if let next = self.nextStep { return next.value }
        if let problem {
            return String(localized: problem)
        }
        if let step = fingerStep {
            if isGuidance { return step.target.name + " · " + step.target.line }
            return String(localized: step.target.fingerLine(touchesPicture: touchesPicture))
        }
        guard case let .ended(end) = state else {
            return String(localized: "\(macName) looks for: \(request)")
        }
        if end == .lost, isStepApproved {
            return String(
                localized: "Vetro does not know if the step happened. Look at \(macName) before you ask again."
            )
        }
        return end.sentence(on: macName, nextStep: nextStep)
    }
}

extension WorkspaceStore {
    var askOffLine: LocalizedStringResource? {
        guard screenState.isAskOnMac == false else {
            return nil
        }
        return "Off on \(macDisplayName). Turn it on there in Vetro, Settings, Ask."
    }

    func sentence(of ask: ClientAsk) -> String {
        ask.sentence(touchesPicture: touchesPicture, nextStep: nextStep(for:))
    }
}

extension AskTarget {
    func fingerLine(touchesPicture: Bool) -> LocalizedStringResource {
        touchesPicture ? "Tap “\(name)” in the picture." : "Click “\(name)” in the picture."
    }

    var line: String {
        let part = String(localized: isInWebPage ? "Part of a web page" : kind.name)
        return "\(part) · \(String(localized: frame.place))"
    }
}

private extension PictureFrame {
    var place: LocalizedStringResource {
        let column = min(Int(unitRect.midX * 3), 2)
        let row = min(Int(unitRect.midY * 3), 2)
        return switch (row, column) {
        case (0, 0): "Top left"
        case (0, 1): "Top"
        case (0, _): "Top right"
        case (1, 0): "Left"
        case (1, 1): "Middle"
        case (1, _): "Right"
        case (_, 0): "Bottom left"
        case (_, 1): "Bottom"
        default: "Bottom right"
        }
    }
}

extension AskTargetKind {
    var name: LocalizedStringResource {
        switch self {
        case .button: "Button"
        case .link: "Link"
        case .tab: "Tab"
        case .onOffSwitch: "Switch"
        case .menu: "Menu"
        case .field: "Text field"
        }
    }
}
