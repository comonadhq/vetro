import SwiftUI

private let palette = KitPalette.standard

struct SettingsSheetView: View {
    let store: WorkspaceStore
    var onOpenPlanPage: () -> Void = {}
    var aboutContent: AboutSettingsContent = .live()

    @Environment(\.dismiss) private var dismiss
    @AppStorage(ClientAppearancePreference.storageKey) private var appearanceRawValue = ClientAppearancePreference
        .system.rawValue
    @State private var query: String
    @State private var activeDestination: SettingsDestination?
    @State private var showingThirdPartyNotices: Bool

    init(
        store: WorkspaceStore,
        initialQuery: String = "",
        initialDestination: SettingsDestination? = nil,
        initialShowingThirdPartyNotices: Bool = false,
        aboutContent: AboutSettingsContent = .live(),
        onOpenPlanPage: @escaping () -> Void = {}
    ) {
        self.store = store
        self.aboutContent = aboutContent
        self.onOpenPlanPage = onOpenPlanPage
        _query = State(initialValue: initialQuery)
        _activeDestination = State(initialValue: initialDestination)
        _showingThirdPartyNotices = State(initialValue: initialShowingThirdPartyNotices)
    }

    private var appearance: ClientAppearancePreference {
        ClientAppearancePreference(rawValue: appearanceRawValue) ?? .system
    }

    private var filteredRows: [SettingsRow] {
        SettingsIndex.settingsSearch(query)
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
                    VStack(spacing: 0) {
                        indexScrollContent
                        KitSearchField(
                            prompt: "Search Settings",
                            identifier: "settings.searchField",
                            text: $query
                        )
                    }
                }
            }
        )
    }

    private var indexScrollContent: some View {
        settingsList
            .task { await store.loadSubscription() }
    }

    private var settingsList: some View {
        KitScrollPage {
            if filteredRows.isEmpty {
                KitCard {
                    Text(SettingsIndex.emptyMessage(for: query))
                        .font(.body)
                        .foregroundStyle(palette.textSecondary.color)
                        .frame(maxWidth: .infinity)
                        .padding(.horizontal, KitMetrics.rowInset)
                        .padding(.vertical, 24)
                }
            } else {
                let grouped = groupedSections(for: filteredRows)
                ForEach(grouped, id: \.section) { group in
                    KitCard {
                        ForEach(group.rows) { row in
                            settingsRowView(row)
                        }
                    }
                }
            }
        }
    }

    private func settingsRowView(_ row: SettingsRow) -> some View {
        KitRow(
            glyph: KitRowGlyph(systemImage: row.systemImage, tint: row.tint),
            title: row.title,
            subtitle: query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : row.subtitle,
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
        case .keyboardTrackpad:
            EmptyView()
        case .security:
            Text(store.faceIDLockController.isLockEnabled ? "On" : "Off")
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
        case .keyboardTrackpad:
            KeyboardTrackpadSettingsView(store: store)
        case .security:
            SecuritySettingsView(store: store)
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

    private func groupedSections(for rows: [SettingsRow]) -> [(section: SettingsSectionKind, rows: [SettingsRow])] {
        SettingsSectionKind.allCases.compactMap { section in
            let sectionRows = rows.filter { $0.section == section }
            return sectionRows.isEmpty ? nil : (section: section, rows: sectionRows)
        }
    }
}
