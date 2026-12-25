import Foundation
import SwiftUI

enum SettingsDestination: String, CaseIterable, Hashable, Identifiable, Sendable {
    case tailscale
    case deviceGroups
    case general
    case start
    case keyboardTrackpad
    case security
    case plan
    case diagnostics
    case about

    var id: Self {
        self
    }

    var pageTitle: LocalizedStringResource {
        switch self {
        case .tailscale: "Tailscale"
        case .deviceGroups: "Device Groups"
        case .general: "General"
        case .start: "When Vetro Opens"
        case .keyboardTrackpad: "Keyboard & Trackpad"
        case .security: "Security"
        case .plan: "Plan"
        case .diagnostics: "Diagnostics"
        case .about: "About"
        }
    }
}

enum SettingsSectionKind: Int, CaseIterable, Identifiable, Sendable {
    case connections
    case preferences
    case account

    var id: Int {
        rawValue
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
    let buildMode: String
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
        buildMode: String,
        catalog: ThirdPartyNoticeCatalog = (try? ThirdPartyNoticeCatalog.load()) ?? .empty
    ) {
        self.version = version
        self.build = build
        self.buildMode = buildMode
        self.catalog = catalog
    }

    static func live(bundle: Bundle = .main) -> Self {
        let version = bundle.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "1.0"
        let build = bundle.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "1"
        let catalog = (try? ThirdPartyNoticeCatalog.load(from: bundle)) ?? .empty
        return Self(
            version: version,
            build: build,
            buildMode: ClientRuntimeInfo.statusSummary,
            catalog: catalog
        )
    }

    var allAboutPageStrings: [String] {
        [version, build, buildMode, "Third-Party Licenses", "Go runtime and linked open-source libraries"]
            + primaryLicenses.flatMap { [$0.name, $0.version, $0.license, $0.notice, $0.licenseText] }
    }

    var allVisibleStrings: [String] {
        allAboutPageStrings
            + thirdPartyNotices.flatMap { [$0.name, $0.version, $0.license, $0.notice, $0.licenseText] }
    }
}

enum SettingsIndex {
    static let rows = [
        SettingsRow(
            destination: .tailscale,
            section: .connections,
            systemImage: "point.3.connected.trianglepath.dotted",
            tint: .teal
        ),
        SettingsRow(
            destination: .deviceGroups,
            section: .connections,
            systemImage: "square.stack.3d.up.fill",
            tint: .indigo
        ),
        SettingsRow(destination: .general, section: .preferences, systemImage: "gearshape.fill", tint: .gray),
        SettingsRow(destination: .start, section: .preferences, systemImage: "play.fill", tint: .green),
        SettingsRow(
            destination: .keyboardTrackpad,
            section: .preferences,
            systemImage: "keyboard.fill",
            tint: .indigo
        ),
        SettingsRow(destination: .security, section: .preferences, systemImage: "lock.fill", tint: .green),
        SettingsRow(destination: .plan, section: .account, systemImage: "sparkles", tint: .purple),
        SettingsRow(destination: .diagnostics, section: .account, systemImage: "waveform.path.ecg", tint: .orange),
        SettingsRow(destination: .about, section: .account, systemImage: "info.circle.fill", tint: .gray)
    ]
}
