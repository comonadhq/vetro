import CoreProtocol
import SwiftUI

extension ApprovalSubject {
    var kind: LocalizedStringResource {
        switch self {
        case .test: "Test request"
        }
    }

    var title: LocalizedStringResource {
        switch self {
        case .test: "Approve a Test?"
        }
    }

    func effect(on macName: String) -> LocalizedStringResource {
        switch self {
        case .test: "\(macName) shows that your answer arrived. Nothing else happens."
        }
    }

    var note: LocalizedStringResource {
        switch self {
        case .test: "Requests reach this device only while Vetro is open and connected to the Mac."
        }
    }

    func doneText(on macName: String) -> LocalizedStringResource {
        switch self {
        case .test: "The test worked. \(macName) has your answer."
        }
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
            Self.result(of: .denied, for: request.subject, on: macName)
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
        let nothing: LocalizedStringResource = "Nothing happened on \(macName)."
        return switch end {
        case .done:
            ApprovalResult(
                title: "Approved",
                sentence: subject.doneText(on: macName),
                glyph: KitRowGlyph(systemImage: "checkmark.circle.fill", tint: .green)
            )
        case .denied:
            ApprovalResult(
                title: "Denied",
                sentence: nothing,
                glyph: KitRowGlyph(systemImage: "xmark.circle.fill", tint: .gray)
            )
        case .expired:
            ApprovalResult(
                title: "Time Ran Out",
                sentence: nothing,
                glyph: KitRowGlyph(systemImage: "clock.badge.exclamationmark", tint: .orange)
            )
        case .withdrawn:
            ApprovalResult(title: "The Request Ended", sentence: nothing, glyph: .warning)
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
    fileprivate static let warning = Self(systemImage: "exclamationmark.triangle.fill", tint: .orange)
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
