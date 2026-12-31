import SwiftUI

private let palette = KitPalette.standard

struct PrivacySettingsView: View {
    let store: WorkspaceStore
    @Environment(\.openURL) private var openURL
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorSchemeContrast) private var contrast
    @State private var isCustomizing: Bool

    init(store: WorkspaceStore) {
        self.store = store
        _isCustomizing = State(initialValue: store.privacyChoice.level == nil)
    }

    private var lock: FaceIDLockController {
        store.faceIDLockController
    }

    private var checkName: String {
        lock.canUseBiometrics
            ? String(localized: lock.lockPresentation.displayName)
            : String(localized: "Face ID or Touch ID")
    }

    private var hiddenFooter: LocalizedStringResource {
        reduceTransparency || contrast == .increased
            ? "Reduce Transparency or Increase Contrast is on, so Vetro always shows the plain page."
            : "The app switcher shows the same."
    }

    var body: some View {
        KitScrollPage {
            levels
            problem
            customize
            if isCustomizing {
                details
            }
            if store.alerts.isInThisBuild {
                alerts
            }
            KitSection(header: ClientLegalLinks.sectionTitle) {
                ForEach(ClientLegalLinks.securitySettingsLinks) { link in
                    ClientLegalLinkRow(link: link)
                }
            }
        }
        .disabled(lock.isLocked)
        .onAppear { lock.forgetProblem() }
        .onChange(of: store.shownFunction, initial: true) { _, function in
            if function == .appLock || function == .confirmWindowButtons {
                isCustomizing = true
            }
        }
    }

    private var levels: some View {
        KitSection(footer: "On every level, the connection to your Mac is end-to-end encrypted.") {
            ForEach(PrivacyLevel.allCases, id: \.self) { level in
                ChoiceRow(
                    title: level.title,
                    subtitle: level.summary(checkName: checkName),
                    isSelected: store.privacyChoice.level == level
                ) {
                    change { $0 = level.choice }
                }
                .accessibilityIdentifier("settings.privacy.\(level.rawValue)")
            }
        }
        .home(.privacyLevel)
    }

    @ViewBuilder
    private var problem: some View {
        switch lock.lastAuthOutcome {
        case let .unavailable(reason):
            KitCard {
                KitRow(
                    glyph: KitRowGlyph(systemImage: "exclamationmark.triangle.fill", tint: .caution),
                    verbatimTitle: reason
                )
                KitActionRow(title: "Open Settings") {
                    if let settings = URL(string: UIApplication.openSettingsURLString) {
                        openURL(settings)
                    }
                }
            }
        case let .failed(reason):
            KitCard {
                KitRow(
                    glyph: KitRowGlyph(systemImage: "exclamationmark.triangle.fill", tint: .caution),
                    verbatimTitle: reason
                )
            }
        case .lockedOut:
            KitCard {
                KitRow(
                    glyph: KitRowGlyph(systemImage: "exclamationmark.triangle.fill", tint: .caution),
                    title: lock.lockPresentation.lockoutMessage
                )
            }
        case .authenticated, .passcode, .cancelled, .interrupted, .none:
            EmptyView()
        }
    }

    private var customize: some View {
        KitCard {
            KitRow(
                title: "Customize",
                action: {
                    withAnimation(KitMotion.follow.animation(reduceMotion: reduceMotion)) { isCustomizing.toggle() }
                },
                trailing: {
                    Image(systemName: isCustomizing ? "chevron.up" : "chevron.down")
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(palette.textSecondary.color)
                        .accessibilityHidden(true)
                }
            )
            .accessibilityValue(isCustomizing ? Text("Expanded") : Text("Collapsed"))
            .accessibilityIdentifier("settings.privacy.customize")
        }
    }

    @ViewBuilder
    private var details: some View {
        KitCard {
            FunctionSwitch(
                .appLock,
                block: store.block(of: .appLock),
                isOn: Binding(
                    get: { store.privacyChoice.hasAppLock },
                    set: { isOn in change { $0.hasAppLock = isOn } }
                )
            )
        }
        KitSection(header: "When Vetro Is Hidden", footer: hiddenFooter) {
            ForEach(CoverStrength.allCases, id: \.self) { cover in
                ChoiceRow(title: cover.title, isSelected: store.privacyChoice.cover == cover) {
                    change { $0.cover = cover }
                }
                .accessibilityIdentifier("settings.privacy.cover.\(cover.rawValue)")
            }
        }
        KitSection(header: "Before Vetro Acts on Your Mac", footer: store.privacyChoice.actions.summary) {
            ForEach([MacActionBiometricPolicy.off, .oncePerSession, .everyAction], id: \.self) { policy in
                ChoiceRow(title: policy.title, isSelected: store.privacyChoice.actions == policy) {
                    change { $0.actions = policy }
                }
                .accessibilityIdentifier("settings.confirmMacActions.\(policy.rawValue)")
            }
            FunctionSwitch(
                .confirmWindowButtons,
                block: store.block(of: .confirmWindowButtons),
                isOn: Binding(
                    get: { store.privacyChoice.confirmsWindowButtons },
                    set: { isOn in change { $0.confirmsWindowButtons = isOn } }
                )
            )
        }
    }

    private func change(_ edit: (inout PrivacyChoice) -> Void) {
        var next = store.privacyChoice
        edit(&next)
        Task { await store.setPrivacy(next) }
    }

    private var alertFooter: LocalizedStringResource {
        if store.alerts.isUnavailable {
            return "Vetro couldn’t update alerts in iCloud. Check your connection and try again."
        }
        if store.alerts.isDenied {
            return "Notifications are off for Vetro. Turn them on in the Settings app, and then turn this on again."
        }
        return "Use the same Apple Account on both devices. Alerts hide the Mac name and request. Answer in Vetro."
    }

    private var alerts: some View {
        KitSection(footer: alertFooter) {
            FunctionSwitch(
                .macAlerts,
                block: store.block(of: .macAlerts),
                isOn: Binding(
                    get: { store.alerts.isOn },
                    set: { isOn in Task { await store.setAlerts(isOn) } }
                )
            )
        }
    }
}

private struct ChoiceRow: View {
    let title: LocalizedStringResource
    var subtitle: LocalizedStringResource?
    let isSelected: Bool
    let action: () -> Void

    var body: some View {
        KitRow(title: title, subtitle: subtitle, action: action) {
            Image(systemName: "checkmark")
                .font(.body.weight(.semibold))
                .foregroundStyle(palette.textAction.color)
                .opacity(isSelected ? 1 : 0)
                .accessibilityHidden(true)
        }
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}
