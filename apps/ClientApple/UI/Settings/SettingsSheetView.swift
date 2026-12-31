import SwiftUI

private let palette = KitPalette.standard

struct SettingsSheetView: View {
    let store: WorkspaceStore
    var onOpenPlanPage: () -> Void = {}
    var aboutContent: AboutSettingsContent = .live()

    @Environment(\.dismiss) private var dismiss
    @AppStorage(ClientAppearancePreference.storageKey) private var appearanceRawValue = ClientAppearancePreference
        .system.rawValue
    @State private var activeDestination: SettingsDestination?
    @State private var showingThirdPartyNotices: Bool

    init(
        store: WorkspaceStore,
        initialDestination: SettingsDestination? = nil,
        initialShowingThirdPartyNotices: Bool = false,
        aboutContent: AboutSettingsContent = .live(),
        onOpenPlanPage: @escaping () -> Void = {}
    ) {
        self.store = store
        self.aboutContent = aboutContent
        self.onOpenPlanPage = onOpenPlanPage
        _activeDestination = State(initialValue: initialDestination)
        _showingThirdPartyNotices = State(initialValue: initialShowingThirdPartyNotices)
    }

    private var appearance: ClientAppearancePreference {
        ClientAppearancePreference(rawValue: appearanceRawValue) ?? .system
    }

    private var sheetTitle: LocalizedStringResource {
        if activeDestination == .about, showingThirdPartyNotices {
            return "Third-Party Licenses"
        }
        return activeDestination?.pageTitle ?? "Settings"
    }

    var body: some View {
        KitSheet(
            title: sheetTitle,
            onBack: activeDestination == nil ? nil : {
                if activeDestination == .about, showingThirdPartyNotices {
                    showingThirdPartyNotices = false
                } else {
                    activeDestination = nil
                }
            },
            onClose: { dismiss() },
            content: {
                if let activeDestination {
                    if activeDestination == .about, showingThirdPartyNotices {
                        ThirdPartyNoticesView(entries: aboutContent.thirdPartyNotices)
                    } else {
                        destinationView(activeDestination)
                    }
                } else {
                    settingsList
                        .task { await store.loadSubscription() }
                }
            }
        )
    }

    private var settingsList: some View {
        KitScrollPage {
            ForEach(SettingsSectionKind.allCases) { section in
                KitCard {
                    ForEach(SettingsIndex.rows.filter { $0.section == section }) { row in
                        settingsRowView(row)
                    }
                }
            }
            KitCard {
                ForEach(ClientLegalLinks.settingsHelpLinks) { link in
                    ClientLegalLinkRow(link: link)
                }
            }
        }
    }

    private func settingsRowView(_ row: SettingsRow) -> some View {
        KitRow(
            glyph: KitRowGlyph(systemImage: row.systemImage, tint: row.tint),
            title: row.destination.pageTitle,
            action: { activeDestination = row.destination },
            trailing: {
                HStack(spacing: 8) {
                    trailingValue(for: row.destination)
                    KitChevron()
                }
            }
        )
    }

    @ViewBuilder
    private func trailingValue(for destination: SettingsDestination) -> some View {
        switch destination {
        case .tailscale:
            Text(store.tailnetPageStatus().word)
                .foregroundStyle(palette.textSecondary.color)
        case .deviceGroups:
            Text(verbatim: "\(store.deviceGroups.count)")
                .foregroundStyle(palette.textSecondary.color)
        case .general:
            Text(appearance.title)
                .foregroundStyle(palette.textSecondary.color)
        case .start, .keyboardTrackpad:
            EmptyView()
        case .privacy:
            Text(store.privacyChoice.level?.title ?? "Custom")
                .foregroundStyle(palette.textSecondary.color)
        case .plan:
            if store.entitlementSnapshot.mode.requiresSubscriptionCheck {
                Text(store.planDetails.title)
                    .foregroundStyle(palette.textSecondary.color)
            }
        case .diagnostics:
            EmptyView()
        case .about:
            Text(verbatim: aboutContent.version)
                .foregroundStyle(palette.textSecondary.color)
        }
    }

    @ViewBuilder
    private func destinationView(_ destination: SettingsDestination) -> some View {
        switch destination {
        case .tailscale:
            TailnetPageView(store: store)
        case .deviceGroups:
            DeviceGroupsPageView(store: store)
        case .general:
            GeneralSettingsView()
        case .start:
            StartSettingsView(store: store)
        case .keyboardTrackpad:
            KeyboardTrackpadSettingsView(store: store)
        case .privacy:
            PrivacySettingsView(store: store)
        case .plan:
            PlanSettingsView(store: store, onOpenPlanPage: onOpenPlanPage)
        case .diagnostics:
            DiagnosticsSettingsView(store: store)
        case .about:
            AboutSettingsView(
                content: aboutContent,
                onOpenThirdPartyNotices: { showingThirdPartyNotices = true }
            )
        }
    }
}
