import CoreProtocol
import SwiftUI

extension ApprovalSubject {
    var kind: LocalizedStringResource {
        switch self {
        case .test: "Test request"
        case .agentCommand: "Run a command"
        case .askStep: "The step that you asked for"
        case let .macPrompt(prompt):
            prompt.prompt == .permission ? "Permission request" : "Mac dialog"
        }
    }

    var title: LocalizedStringResource {
        switch self {
        case .test: "Approve a Test?"
        case .agentCommand: "Run This Command?"
        case let .askStep(step): step.question
        case let .macPrompt(prompt):
            prompt.prompt == .permission ? "Allow Mac Permission?" : "Answer Mac Dialog?"
        }
    }

    func effect(on macName: String) -> LocalizedStringResource {
        switch self {
        case .test:
            "\(macName) shows that your answer arrived. Nothing else happens."
        case .agentCommand:
            "A coding agent asks. The command runs with all your rights on \(macName)."
        case let .askStep(step):
            step.isFoundByAI
                ? "An AI on \(macName) found this in \(step.app). It can be wrong, so look at the frame in the picture."
                : "This is the exact name in \(step.app). Look at the frame in the picture."
        case let .macPrompt(prompt):
            prompt.prompt == .permission
                ? "macOS asks for permission on \(macName). Approving presses “\(prompt.allowLabel)”."
                : "macOS shows a dialog on \(macName). Approving presses “\(prompt.allowLabel)”."
        }
    }

    var note: LocalizedStringResource {
        switch self {
        case .test: "Requests reach this device only while Vetro is open and connected to the Mac."
        case .agentCommand: "Vetro does not check what the command does."
        case let .askStep(step): step.note
        case .macPrompt: "Vetro checks that the dialog is still open before acting."
        }
    }

    func doneText(on macName: String) -> LocalizedStringResource {
        switch self {
        case .test:
            "The test worked. \(macName) has your answer."
        case .agentCommand:
            "The agent on \(macName) can run it. Vetro does not see its result."
        case .askStep:
            "Look at the picture to see what changed."
        case let .macPrompt(prompt):
            "Vetro pressed “\(prompt.allowLabel)” on \(macName)."
        }
    }

    func noApprovalText(on macName: String) -> LocalizedStringResource {
        switch self {
        case .test, .askStep:
            "Nothing happened on \(macName)."
        case .agentCommand:
            "This phone sent no approval. Look at \(macName) to see what happened."
        case let .macPrompt(prompt):
            "Vetro pressed “\(prompt.denyLabel)” on \(macName)."
        }
    }

    func expiredText(on macName: String) -> LocalizedStringResource {
        switch self {
        case .test, .askStep:
            "Nothing happened on \(macName)."
        case .agentCommand:
            "The agent got no approval in time. Look at \(macName) to see what happened."
        case .macPrompt:
            "The dialog on \(macName) got no answer in time."
        }
    }

    func withdrawnText(on macName: String) -> LocalizedStringResource {
        switch self {
        case .test, .askStep:
            "Nothing happened on \(macName)."
        case .agentCommand:
            "The agent does not wait any more. Look at \(macName) to see what happened."
        case .macPrompt:
            "The dialog on \(macName) closed."
        }
    }
}

private extension AskStep {
    var question: LocalizedStringResource {
        switch action {
        case .press: "Press “\(target.name)”?"
        case .turnOn: "Turn On “\(target.name)”?"
        case .turnOff: "Turn Off “\(target.name)”?"
        case .type: "Type This in “\(target.name)”?"
        }
    }

    var note: LocalizedStringResource {
        switch (typedText == nil, target.isInWebPage) {
        case (true, true): "This is a part of a web page. The page chose its name."
        case (true, false): "The Mac does this one time."
        case (false, true): "This is a field of a web page. Vetro adds the text after the text that is in it."
        case (false, false): "Vetro adds the text after the text that is in the field."
        }
    }

    var typedText: String? {
        if case let .type(text) = action { text } else { nil }
    }
}

extension ApprovalSubject {
    var exactText: (folder: String?, text: String)? {
        switch self {
        case .test: nil
        case let .agentCommand(command): (command.folder, command.command)
        case let .askStep(step): step.typedText.map { (nil, $0) }
        case let .macPrompt(prompt):
            (nil, prompt.message.isEmpty ? prompt.title : "\(prompt.title)\n\n\(prompt.message)")
        }
    }

    var isAskStep: Bool {
        if case .askStep = self { true } else { false }
    }

    var isMacPrompt: Bool {
        if case .macPrompt = self { true } else { false }
    }
}

struct ApprovalResult {
    let title: LocalizedStringResource
    let sentence: LocalizedStringResource
    let glyph: KitRowGlyph
}

extension ApprovalCard {
    var closesByItself: Bool {
        phase == .ended(.done) || phase == .ended(.denied)
    }

    func progressText(on macName: String) -> LocalizedStringResource {
        if case .queued = phase {
            "Sending your answer."
        } else {
            "Answer sent. Waiting for \(macName)."
        }
    }

    func result(on macName: String) -> ApprovalResult? {
        switch phase {
        case .asking, .checkingPerson, .queued(.approved), .waitingForMac(.approved):
            nil
        case .queued(.denied), .waitingForMac(.denied):
            request.subject.isMacPrompt
                ? nil
                : Self.result(of: .denied, for: request.subject, on: macName)
        case let .ended(end):
            Self.result(of: end, for: request.subject, on: macName)
        case .unknownResult:
            ApprovalResult(
                title: "No Result",
                sentence: "The connection ended after your answer. Look at \(macName) to see what happened.",
                glyph: .warning
            )
        }
    }

    private static func result(
        of end: ApprovalEnd,
        for subject: ApprovalSubject,
        on macName: String
    ) -> ApprovalResult {
        switch end {
        case .done:
            ApprovalResult(
                title: "Approved",
                sentence: subject.doneText(on: macName),
                glyph: KitRowGlyph(systemImage: "checkmark.circle.fill", tint: .green)
            )
        case .denied:
            ApprovalResult(
                title: "Denied",
                sentence: subject.noApprovalText(on: macName),
                glyph: KitRowGlyph(systemImage: "xmark.circle.fill", tint: .gray)
            )
        case .expired:
            ApprovalResult(
                title: "Time Ran Out",
                sentence: subject.expiredText(on: macName),
                glyph: KitRowGlyph(systemImage: "clock.badge.exclamationmark", tint: .caution)
            )
        case .withdrawn:
            ApprovalResult(
                title: "The Request Ended",
                sentence: subject.withdrawnText(on: macName),
                glyph: .warning
            )
        case .changed:
            ApprovalResult(
                title: "The Request Changed",
                sentence: "Something changed on \(macName), so it did nothing.",
                glyph: .warning
            )
        case .failed:
            ApprovalResult(
                title: "The Mac Could Not Finish",
                sentence: "Look at \(macName) before you try again.",
                glyph: .warning
            )
        }
    }
}

extension KitRowGlyph {
    static let approval = Self(systemImage: "questionmark.bubble.fill", tint: .blue)
    fileprivate static let warning = Self(systemImage: "exclamationmark.triangle.fill", tint: .caution)
}

struct ApprovalTimeText: View {
    let endsAt: ContinuousClock.Instant

    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { _ in
            let left = Duration.seconds(max(.zero, (endsAt - .now).components.seconds))
            Text(verbatim: left.formatted(.time(pattern: .minuteSecond)))
                .monospacedDigit()
                .accessibilityLabel(Text("Time left"))
                .accessibilityValue(Text(verbatim: left.formatted(.units(allowed: [.minutes, .seconds], width: .wide))))
        }
    }
}
