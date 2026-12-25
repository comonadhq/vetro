import CoreProtocol
import SwiftUI

private let palette = KitPalette.standard

extension InputBlockReason {
    var title: LocalizedStringResource {
        switch self {
        case .viewOnly: "View-Only is on."
        case .accessibilityMissing: "The Mac does not let Vetro control it."
        case .screenRecordingMissing: "The Mac does not let Vetro see the screen."
        case .screenLocked: "The Mac is locked."
        case .passwordField: "A password field is open on the Mac."
        case .sharingStopped: "Someone stopped sharing on the Mac."
        }
    }

    var nextStep: LocalizedStringResource {
        switch self {
        case .viewOnly: "Turn it off in Vetro on the Mac."
        case .accessibilityMissing: "Open Vetro on the Mac and allow Accessibility."
        case .screenRecordingMissing: "Open Vetro on the Mac and allow Screen Recording."
        case .screenLocked: "Unlock it on the Mac to continue."
        case .passwordField: "macOS blocks remote input there. Finish it on the Mac."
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

struct InputBlockBannerView: View {
    let reason: InputBlockReason
    let onDismiss: () -> Void

    private static let visibleTime: Duration = .seconds(6)

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: reason.systemImage)
                .font(.body.weight(.semibold))
                .foregroundStyle(KitTint.orange.color)
            VStack(alignment: .leading, spacing: 1) {
                Text(reason.title)
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(palette.textPrimary.color)
                Text(reason.nextStep)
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
        .accessibilityValue(Text(reason.nextStep))
        .accessibilityAction(named: "Dismiss", onDismiss)
        .accessibilityIdentifier("workspace.inputBlockBanner")
        .padding(.horizontal, 12)
        .padding(.top, 6)
        .task(id: reason) {
            AccessibilityNotification.Announcement(String(localized: reason.title)).post()
            try? await Task.sleep(for: Self.visibleTime)
            guard !Task.isCancelled else {
                return
            }
            onDismiss()
        }
    }
}
