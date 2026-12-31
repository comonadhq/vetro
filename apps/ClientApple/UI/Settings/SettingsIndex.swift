import Foundation
import SwiftUI

enum SettingsDestination: String, CaseIterable, Hashable, Identifiable, Sendable {
    case start
    case startScreen
    case tailscale
    case deviceGroups
    case alerts
    case privacy
    case keyboardTrackpad
    case appearance
    case plan
    case help
    case diagnostics
    case about

    var id: Self {
        self
    }

    var pageTitle: LocalizedStringResource {
        switch self {
        case .tailscale: "Tailscale"
        case .deviceGroups: "Device Groups"
        case .alerts: VetroFunction.macAlerts.title
        case .appearance: VetroFunction.appearance.title
        case .start: "When Vetro Opens"
        case .startScreen: "Start the Same Way"
        case .keyboardTrackpad: "Keyboard & Trackpad"
        case .privacy: "Privacy"
        case .plan: "Plan"
        case .help: "Help"
        case .diagnostics: "Diagnostics"
        case .about: "About"
        }
    }

    var parent: Self? {
        switch self {
        case .startScreen: .start
        case .diagnostics: .help
        case .start, .tailscale, .deviceGroups, .alerts, .privacy, .keyboardTrackpad, .appearance, .plan, .help,
             .about: nil
        }
    }
}

enum SettingsSectionKind: Int, CaseIterable, Identifiable, Sendable {
    case macs
    case device
    case vetro

    var id: Int {
        rawValue
    }

    func title(isPad: Bool) -> LocalizedStringResource {
        switch self {
        case .macs: "Your Macs"
        case .device: isPad ? "This iPad" : "This iPhone"
        case .vetro: "Vetro"
        }
    }
}

struct SettingsRow: Equatable, Identifiable, Sendable {
    let destination: SettingsDestination
    let section: SettingsSectionKind
    let systemImage: String
    let tint: KitTint

    var id: SettingsDestination {
        destination
    }
}

enum ClientAppearancePreference: String, CaseIterable, Identifiable, Sendable {
    static let storageKey = "uk.co.comonad.vetro.client.appearance"

    case system
    case light
    case dark

    var id: String {
        rawValue
    }

    var title: LocalizedStringResource {
        switch self {
        case .system: "System"
        case .light: "Light"
        case .dark: "Dark"
        }
    }

    var colorScheme: ColorScheme? {
        switch self {
        case .system: nil
        case .light: .light
        case .dark: .dark
        }
    }
}

struct AboutSettingsContent: Equatable, Sendable {
    let version: String
    let build: String
    let catalog: ThirdPartyNoticeCatalog

    var primaryLicenses: [ThirdPartyNoticeEntry] {
        catalog.primaryEntries
    }

    var thirdPartyNotices: [ThirdPartyNoticeEntry] {
        catalog.thirdPartyEntries
    }

    init(
        version: String,
        build: String,
        catalog: ThirdPartyNoticeCatalog = (try? ThirdPartyNoticeCatalog.load()) ?? .empty
    ) {
        self.version = version
        self.build = build
        self.catalog = catalog
    }

    static func live(bundle: Bundle = .main) -> Self {
        let version = bundle.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "1.0"
        let build = bundle.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "1"
        let catalog = (try? ThirdPartyNoticeCatalog.load(from: bundle)) ?? .empty
        return Self(
            version: version,
            build: build,
            catalog: catalog
        )
    }

    var allAboutPageStrings: [String] {
        [version, build, "Third-Party Licenses", "Go runtime and linked open-source libraries"]
            + primaryLicenses.flatMap { [$0.name, $0.version, $0.license, $0.notice, $0.licenseText] }
    }

    var allVisibleStrings: [String] {
        allAboutPageStrings
            + thirdPartyNotices.flatMap { [$0.name, $0.version, $0.license, $0.notice, $0.licenseText] }
    }
}

enum SettingsIndex {
    static let rows = [
        SettingsRow(destination: .start, section: .macs, systemImage: "play.fill", tint: .green),
        SettingsRow(
            destination: .tailscale,
            section: .macs,
            systemImage: "point.3.connected.trianglepath.dotted",
            tint: .teal
        ),
        SettingsRow(
            destination: .deviceGroups,
            section: .macs,
            systemImage: "square.stack.3d.up.fill",
            tint: .indigo
        ),
        SettingsRow(destination: .alerts, section: .device, systemImage: "bell.badge.fill", tint: .blue),
        SettingsRow(destination: .privacy, section: .device, systemImage: "lock.fill", tint: .green),
        SettingsRow(destination: .keyboardTrackpad, section: .device, systemImage: "keyboard.fill", tint: .indigo),
        SettingsRow(destination: .appearance, section: .device, systemImage: "circle.lefthalf.filled", tint: .gray),
        SettingsRow(destination: .plan, section: .vetro, systemImage: "sparkles", tint: .purple),
        SettingsRow(destination: .help, section: .vetro, systemImage: "questionmark", tint: .blue),
        SettingsRow(destination: .about, section: .vetro, systemImage: "info.circle.fill", tint: .gray)
    ]

    @MainActor
    static func rows(in section: SettingsSectionKind, of store: WorkspaceStore) -> [SettingsRow] {
        rows.filter { row in
            row.section == section
                && (row.destination != .deviceGroups || store.offersDeviceGroups)
                && (row.destination != .alerts || store.alerts.isInThisBuild)
        }
    }
}

extension WorkspaceStore {
    var offersDeviceGroups: Bool {
        pairedHosts.count > 1 || !deviceGroups.isEmpty
    }
}
