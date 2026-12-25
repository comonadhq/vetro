import CoreProtocol
import SwiftUI

private let palette = KitPalette.standard

extension InputBlockReason {
    var title: LocalizedStringResource {
        switch self {
        case .viewOnly: "View-Only is on."
        case .accessibilityMissing: "The Mac does not let Vetro control all apps."
        case .screenRecordingMissing: "The Mac does not let Vetro see the screen."
        case .screenLocked: "The Mac is locked."
        case .passwordField: "A password field is open on the Mac."
        case .sharingStopped: "Someone stopped sharing on the Mac."
        }
    }

    func nextStep(lockedMac: LockedMacStep) -> LocalizedStringResource {
        switch self {
        case .viewOnly: "Turn it off in Vetro on the Mac."
        case .accessibilityMissing: "Open Vetro on the Mac and allow control of all apps."
        case .screenRecordingMissing: "Open Vetro on the Mac and allow Screen Recording."
        case .screenLocked: lockedMac.sentence
        case .passwordField: "Vetro sends no input now. Finish it on the Mac, or click outside the field there."
        case .sharingStopped: "Tap Windows and choose a display to start again."
        }
    }

    var systemImage: String {
        switch self {
        case .viewOnly: "eye.fill"
        case .accessibilityMissing: "hand.raised.fill"
        case .screenRecordingMissing: "rectangle.dashed.badge.record"
        case .screenLocked: "lock.fill"
        case .passwordField: "key.fill"
        case .sharingStopped: "rectangle.on.rectangle.slash"
        }
    }
}

enum LockedMacStep: CaseIterable, Equatable, Sendable {
    case unlockHere
    case needsIPhone
    case turnOnRemoteUnlock
    case finishRemoteUnlock
    case unlockAtTheMac

    var sentence: LocalizedStringResource {
        switch self {
        case .unlockHere: "Tap Unlock on the Mac picture."
        case .needsIPhone: "To unlock it with Vetro, use an iPhone."
        case .turnOnRemoteUnlock: "Turn on Unlock With iPhone in Vetro for Mac."
        case .finishRemoteUnlock: "Set up Unlock With iPhone again in Vetro for Mac."
        case .unlockAtTheMac: "Unlock it on the Mac to continue."
        }
    }
}

extension EnvironmentValues {
    @Entry var isMessageScrolling = false
}

extension MacPrompt {
    var message: LocalizedStringResource {
        switch self {
        case .password: "macOS asks for a password. Type it on the Mac. Vetro does not type it there."
        case .touchID: "macOS asks for Touch ID or your password. Answer it on the Mac."
        case .question: "The Mac shows a message. Look at it there. An app can also send such a message."
        }
    }

    var systemImage: String {
        switch self {
        case .password: "key.fill"
        case .touchID: "touchid"
        case .question: "exclamationmark.bubble.fill"
        }
    }
}

extension View {
    func speakingMacPrompt(of store: WorkspaceStore) -> some View {
        task(id: store.screenState.macPromptCount) {
            if let prompt = store.takeMacPromptToSpeak() {
                AccessibilityNotification.Announcement(String(localized: prompt.message)).post()
            }
        }
    }
}

struct InputBlockBannerView: View {
    let reason: InputBlockReason
    let nextStep: LocalizedStringResource
    let onDismiss: () -> Void

    private static let visibleTime: Duration = .seconds(6)
    private static let longTime: Duration = .seconds(20)
    @Environment(\.accessibilityVoiceOverEnabled) private var isVoiceOverOn
    @Environment(\.isMessageScrolling) private var isScrolling

    static func time(isVoiceOverOn: Bool, isScrolling: Bool) -> Duration {
        isVoiceOverOn || isScrolling ? longTime : visibleTime
    }

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: reason.systemImage)
                .font(.body.weight(.semibold))
                .foregroundStyle(KitTint.orange.color)
            VStack(alignment: .leading, spacing: 1) {
                Text(reason.title)
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(palette.textPrimary.color)
                Text(nextStep)
                    .font(.footnote)
                    .foregroundStyle(palette.textSecondary.color)
            }
            .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 10)
        .glassEffect(
            .regular.tint(palette.barButton.color),
            in: .rect(cornerRadius: KitMetrics.cardRadius, style: .continuous)
        )
        .contentShape(.rect)
        .onTapGesture(perform: onDismiss)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(reason.title))
        .accessibilityValue(Text(nextStep))
        .accessibilityAction(named: "Dismiss", onDismiss)
        .accessibilityIdentifier("workspace.inputBlockBanner")
        .padding(.horizontal, 12)
        .padding(.top, 6)
        .kitSpeaking([reason.title, nextStep])
        .task(id: reason) {
            try? await Task.sleep(for: Self.time(isVoiceOverOn: isVoiceOverOn, isScrolling: isScrolling))
            guard !Task.isCancelled else {
                return
            }
            onDismiss()
        }
    }
}
