import SwiftUI

private let palette = KitPalette.standard

struct SettingsSheetView: View {
    let store: WorkspaceStore
    var onOpenPlanPage: () -> Void = {}
    var onOpenMac: (PairedHostRecord) -> Void = { _ in }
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
        onOpenMac: @escaping (PairedHostRecord) -> Void = { _ in },
        onOpenPlanPage: @escaping () -> Void = {}
    ) {
        self.store = store
        self.aboutContent = aboutContent
        self.onOpenPlanPage = onOpenPlanPage
        self.onOpenMac = onOpenMac
        _activeDestination = State(initialValue: initialDestination == .appearance ? nil : initialDestination)
        _showingThirdPartyNotices = State(initialValue: initialShowingThirdPartyNotices)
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
                    activeDestination = activeDestination?.parent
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
        .onChange(of: activeDestination, initial: true) { store.leftPages.settings = activeDestination }
    }

    private var settingsList: some View {
        KitScrollPage {
            ForEach(SettingsSectionKind.allCases) { section in
                KitSection(header: section.title(isPad: UIDevice.current.userInterfaceIdiom == .pad)) {
                    ForEach(SettingsIndex.rows(in: section, of: store)) { row in
                        settingsRowView(row)
                    }
                }
            }
        }
    }

    @ViewBuilder
    private func settingsRowView(_ row: SettingsRow) -> some View {
        let glyph = KitRowGlyph(systemImage: row.systemImage, tint: row.tint)
        if row.destination == .appearance {
            KitRow(glyph: glyph, title: row.destination.pageTitle) {
                Picker(selection: $appearanceRawValue) {
                    ForEach(ClientAppearancePreference.allCases) { Text($0.title).tag($0.rawValue) }
                } label: {
                    Text(row.destination.pageTitle)
                }
                .labelsHidden()
                .tint(palette.textSecondary.color)
                .padding(.trailing, -10)
                .accessibilityIdentifier("settings.appearance")
            }
            .home(.appearance)
        } else {
            KitRow(
                glyph: glyph,
                title: row.destination.pageTitle,
                action: { activeDestination = row.destination },
                trailing: {
                    HStack(spacing: 8) {
                        trailingValue(for: row.destination)
                            .foregroundStyle(palette.textSecondary.color)
                        KitChevron()
                    }
                }
            )
        }
    }

    @ViewBuilder
    private func trailingValue(for destination: SettingsDestination) -> some View {
        switch destination {
        case .start:
            switch store.startChoices.open {
            case .lastUsed: Text("Last Mac")
            case .list: Text("List")
            case let .mac(key): Text(verbatim: store.pairedHosts.first { $0.publicKeyHex == key }?.hostName ?? "")
            }
        case .tailscale:
            Text(store.tailnetPageStatus().word)
        case .deviceGroups:
            Text(verbatim: "\(store.deviceGroups.count)")
        case .alerts:
            Text(store.alerts.isOn ? "On" : "Off")
        case .privacy:
            Text(store.privacyChoice.level?.title ?? "Custom")
        case .plan:
            if store.entitlementSnapshot.mode.requiresSubscriptionCheck {
                Text(store.planDetails.title)
            }
        case .about:
            Text(verbatim: aboutContent.version)
        case .startScreen, .keyboardTrackpad, .appearance, .help, .diagnostics:
            EmptyView()
        }
    }

    @ViewBuilder
    private func destinationView(_ destination: SettingsDestination) -> some View {
        switch destination {
        case .tailscale:
            TailnetPageView(store: store)
        case .deviceGroups:
            DeviceGroupsPageView(store: store)
        case .alerts:
            AlertsSettingsView(store: store)
        case .appearance:
            EmptyView()
        case .help:
            HelpSettingsView(store: store, onOpenMac: onOpenMac) { activeDestination = .diagnostics }
        case .start:
            StartSettingsView(store: store) { activeDestination = .startScreen }
        case .startScreen:
            StartScreenSettingsView(store: store)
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
