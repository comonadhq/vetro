import SwiftUI

private let palette = KitPalette.standard

struct SettingsSheetView: View {
    let store: WorkspaceStore
    var onConnectHost: (PairedHostRecord) -> Void = { _ in }
    var onOpenPairing: () -> Void = {}
    var onOpenGroupManager: () -> Void = {}
    var onOpenConnectionCheck: (PairedHostRecord) -> Void = { _ in }
    var onOpenCloudflareAuth: (String) -> Void = { _ in }
    var onOpenUpgrade: (UpgradePromptReason) -> Void = { _ in }
    var onOpenTailnetSignIn: (TailnetSignInSheet) -> Void = { _ in }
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
        onConnectHost: @escaping (PairedHostRecord) -> Void = { _ in },
        onOpenPairing: @escaping () -> Void = {},
        onOpenGroupManager: @escaping () -> Void = {},
        onOpenConnectionCheck: @escaping (PairedHostRecord) -> Void = { _ in },
        onOpenCloudflareAuth: @escaping (String) -> Void = { _ in },
        onOpenUpgrade: @escaping (UpgradePromptReason) -> Void = { _ in },
        onOpenTailnetSignIn: @escaping (TailnetSignInSheet) -> Void = { _ in }
    ) {
        self.store = store
        self.aboutContent = aboutContent
        self.onConnectHost = onConnectHost
        self.onOpenPairing = onOpenPairing
        self.onOpenGroupManager = onOpenGroupManager
        self.onOpenConnectionCheck = onOpenConnectionCheck
        self.onOpenCloudflareAuth = onOpenCloudflareAuth
        self.onOpenUpgrade = onOpenUpgrade
        self.onOpenTailnetSignIn = onOpenTailnetSignIn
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
                        bottomSearchBar
                    }
                }
            }
        )
    }

    private var indexScrollContent: some View {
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

    private var bottomSearchBar: some View {
        HStack(spacing: 10) {
            Image(systemName: "magnifyingglass")
                .font(.body.weight(.medium))
                .foregroundStyle(palette.textSecondary.color)
                .accessibilityHidden(true)
            TextField("Search Settings", text: $query)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .foregroundStyle(palette.textPrimary.color)
                .accessibilityIdentifier("settings.searchField")
            if !query.isEmpty {
                Button {
                    query = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundStyle(palette.textSecondary.color)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Clear search")
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 11)
        .background(palette.card.color, in: .capsule)
        .frame(maxWidth: KitMetrics.sheetWidth)
        .padding(.horizontal, KitMetrics.rowInset)
        .padding(.top, 8)
        .padding(.bottom, 12)
        .frame(maxWidth: .infinity)
        .background(palette.canvas.color)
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
                    Image(systemName: "chevron.forward")
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(palette.textSecondary.color)
                        .accessibilityHidden(true)
                }
            }
        )
    }

    @ViewBuilder
    private func trailingValue(for destination: SettingsDestination) -> some View {
        switch destination {
        case .macs:
            Text(verbatim: "\(store.pairedHosts.count)")
                .font(.subheadline.weight(.semibold).monospacedDigit())
                .foregroundStyle(palette.textBadge.color)
                .padding(.horizontal, 9)
                .padding(.vertical, 3)
                .background(palette.badge.color, in: .capsule)
        case .tailscale:
            Text(store.tailnetPageStatus().word)
                .foregroundStyle(palette.textSecondary.color)
        case .cloudflare:
            Text(
                CloudflareSettingsSummary.localizedRowStatusWord(
                    hosts: store.pairedHosts,
                    isCloudflareUnlocked: store.entitlementSnapshot.hasUnlimitedHosts
                )
            )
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
            if let localizedTier = store.entitlementSnapshot.tier.localizedDisplayName {
                Text(localizedTier)
                    .foregroundStyle(palette.textSecondary.color)
            } else {
                Text(verbatim: store.entitlementSnapshot.tier.displayName)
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
        case .macs:
            MacsPageView(
                store: store,
                onConnectHost: onConnectHost,
                onOpenPairing: onOpenPairing,
                onOpenGroupManager: onOpenGroupManager,
                onOpenConnectionCheck: onOpenConnectionCheck,
                onOpenCloudflareAuth: onOpenCloudflareAuth,
                onOpenUpgrade: onOpenUpgrade,
                onOpenTailnetSignIn: onOpenTailnetSignIn
            )
        case .tailscale:
            TailnetPageView(store: store, onUpgrade: onOpenUpgrade)
        case .cloudflare:
            CloudflareSettingsView(
                store: store,
                onOpenCloudflareAuth: onOpenCloudflareAuth,
                onOpenConnectionCheck: onOpenConnectionCheck,
                onOpenPairing: onOpenPairing,
                onUpgrade: onOpenUpgrade
            )
        case .general:
            GeneralSettingsView(store: store)
        case .keyboardTrackpad:
            KeyboardTrackpadSettingsView(store: store)
        case .security:
            SecuritySettingsView(store: store)
        case .plan:
            PlanSettingsView(store: store, onOpenUpgrade: onOpenUpgrade)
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
