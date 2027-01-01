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
        case .passwordField: "Typing and paste are paused. Finish on the Mac or click outside the field there."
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
        case .unlockHere: "Go back to the Mac picture and tap Unlock."
        case .needsIPhone: "To unlock it with Vetro, use an iPhone."
        case .turnOnRemoteUnlock: "Turn on Unlock With iPhone in Vetro for Mac."
        case .finishRemoteUnlock: "Set up Unlock With iPhone again in Vetro for Mac."
        case .unlockAtTheMac: "Unlock it on the Mac to continue."
        }
    }

    var wayOut: LocalizedStringResource {
        switch self {
        case .turnOnRemoteUnlock: """
            Your iPhone cannot unlock it yet. Next time you are at the Mac, open Vetro there and turn on \
            Unlock With iPhone.
            """
        case .finishRemoteUnlock: """
            Your iPhone cannot unlock it now. Next time you are at the Mac, open Vetro there and set up \
            Unlock With iPhone again.
            """
        case .unlockHere, .needsIPhone, .unlockAtTheMac: sentence
        }
    }
}

extension EnvironmentValues {
    @Entry var isMessageScrolling = false
}

extension MacPrompt {
    var message: LocalizedStringResource {
        switch self {
        case .password: "Enter the password on the Mac. You can type, paste, or fill it with biometrics."
        case .permission: "Review the permission on the Mac. Choose Allow or Deny there."
        case .touchID: "Use Touch ID or enter your password on the Mac."
        case .question: "The Mac shows a message. Look at it there. An app can also send such a message."
        }
    }

    var systemImage: String {
        switch self {
        case .password: "key.fill"
        case .touchID: "touchid"
        case .permission: "hand.raised.fill"
        case .question: "exclamationmark.bubble.fill"
        }
    }
}

extension ClientFieldLeave {
    static let leftText: LocalizedStringResource = "Vetro left the field. You can use the Mac again."
}

struct BlockNotice {
    let systemImage: String
    let title: LocalizedStringResource
    let nextStep: LocalizedStringResource
}

extension WorkspaceStore {
    func macPromptMessage(for prompt: MacPrompt) -> LocalizedStringResource {
        switch prompt {
        case .question:
            return prompt.message
        case .permission:
            if negotiatedProtocolFeatures?.contains(.macPromptApprovals) == true {
                return "Permission prompt on the Mac. You can allow, deny, or tap it."
            }
            return prompt.message
        case .password:
            if canOfferBiometricPasswordFill(for: .systemPrompt) {
                return "Mac asks for your password."
            }
            if negotiatedProtocolFeatures?.contains(.passwordTextFocus) == true {
                return prompt.message
            }
            return "Enter the password on the Mac. Vetro can’t type or paste it here."
        case .touchID:
            if canOfferBiometricPasswordFill(for: .systemPrompt) {
                return "Mac asks for your password."
            }
            if isPasswordPromptFillReadyOnMac, passwordFillState.hostState?.isSecureInputActive != true {
                return faceIDLockController.lockPresentation.touchIDPromptHint
            }
            if negotiatedProtocolFeatures?.contains(.passwordTextFocus) == true {
                return prompt.message
            }
            return "Use Touch ID or enter your password on the Mac. This device can’t confirm for you."
        }
    }

    var fieldNotice: BlockNotice {
        let reason = InputBlockReason.passwordField
        guard screenState.fieldLeave.isStillOpen else {
            return BlockNotice(systemImage: reason.systemImage, title: reason.title, nextStep: nextStep(for: reason))
        }
        return BlockNotice(
            systemImage: reason.systemImage,
            title: "The field is still open.",
            nextStep: "Finish it on the Mac."
        )
    }

    func blockNotice(for reason: InputBlockReason) -> BlockNotice {
        reason == .passwordField
            ? fieldNotice
            : BlockNotice(systemImage: reason.systemImage, title: reason.title, nextStep: nextStep(for: reason))
    }
}

struct InputBlockBannerView: View {
    let store: WorkspaceStore
    let notice: BlockNotice

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        let hasAction = store.canLeaveField || store.isLeavingField
        KitBannerLayout(isLargeText: dynamicTypeSize.isAccessibilitySize) {
            Image(systemName: notice.systemImage)
                .font(.body.weight(.semibold))
                .foregroundStyle(KitPalette.standard.textCaution.color)
                .accessibilityHidden(true)
            text
            if store.isLeavingField {
                ProgressView()
                    .controlSize(.small)
                    .frame(width: 44, height: 44)
            } else if store.canLeaveField {
                KitBannerButton(title: "Leave the Field") {
                    Task { await store.leaveField() }
                }
                .accessibilityIdentifier("workspace.leaveField")
            }
        }
        .padding(.leading, 18)
        .padding(.trailing, hasAction ? 8 : 18)
        .padding(.vertical, 5)
        .glassEffect(
            .regular.tint(palette.barButton.color),
            in: .rect(cornerRadius: KitRadius.outer, style: .continuous)
        )
        .contentShape(.rect)
        .onTapGesture { store.runUnlessPalm(store.dismissInputBlockNotice) }
        .padding(.horizontal, 12)
        .padding(.top, 6)
    }

    private var text: some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(notice.title)
                .font(.footnote.weight(.semibold))
                .foregroundStyle(palette.textPrimary.color)
            Text(notice.nextStep)
                .font(.footnote)
                .foregroundStyle(palette.textSecondary.color)
        }
        .fixedSize(horizontal: false, vertical: true)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(notice.title))
        .accessibilityValue(Text(notice.nextStep))
        .accessibilityAction(named: "Dismiss", store.dismissInputBlockNotice)
        .accessibilityIdentifier("workspace.inputBlockBanner")
    }
}
