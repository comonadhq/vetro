import Foundation
import SwiftUI

enum SettingsDestination: String, CaseIterable, Hashable, Identifiable, Sendable {
    case macs
    case tailscale
    case cloudflare
    case general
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
        case .macs: "Macs"
        case .tailscale: "Tailscale"
        case .cloudflare: "Cloudflare"
        case .general: "General"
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
    let title: LocalizedStringResource
    let subtitle: LocalizedStringResource?
    let systemImage: String
    let tint: KitTint
    let keywords: [LocalizedStringResource]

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
    static let allRows: [SettingsRow] = [
        SettingsRow(
            destination: .macs,
            section: .connections,
            title: "Macs",
            subtitle: nil,
            systemImage: "desktopcomputer",
            tint: .blue,
            keywords: ["Paired Macs", "Hosts", "Computers", "Device Groups", "Pair"]
        ),
        SettingsRow(
            destination: .tailscale,
            section: .connections,
            title: "Tailscale",
            subtitle: nil,
            systemImage: "point.3.connected.trianglepath.dotted",
            tint: .teal,
            keywords: ["Remote Access", "Tailnet", "Sign In", "Relay"]
        ),
        SettingsRow(
            destination: .cloudflare,
            section: .connections,
            title: "Cloudflare",
            subtitle: nil,
            systemImage: "cloud.fill",
            tint: .orange,
            keywords: ["Cloudflare Tunnel", "Access", "Remote Access", "Domain", "Service Token", "Dual-WSS"]
        ),
        SettingsRow(
            destination: .general,
            section: .preferences,
            title: "General",
            subtitle: nil,
            systemImage: "gearshape.fill",
            tint: .gray,
            keywords: [
                "Appearance", "Theme", "Light", "Dark", "System",
                "Audio", "Sound", "Mac Audio", "Clipboard", "Clipboard Sync"
            ]
        ),
        SettingsRow(
            destination: .keyboardTrackpad,
            section: .preferences,
            title: "Keyboard & Trackpad",
            subtitle: nil,
            systemImage: "keyboard.fill",
            tint: .indigo,
            keywords: ["Input Check", "Pointer", "Scroll", "Shortcuts", "Gestures", "Trackpad"]
        ),
        SettingsRow(
            destination: .security,
            section: .preferences,
            title: "Security",
            subtitle: "App Lock",
            systemImage: "lock.fill",
            tint: .green,
            keywords: ["App Lock", "Face ID", "Touch ID", "Optic ID", "Privacy", "Privacy Policy", "Legal", "Biometry"]
        ),
        SettingsRow(
            destination: .plan,
            section: .account,
            title: "Plan",
            subtitle: nil,
            systemImage: "sparkles",
            tint: .purple,
            keywords: [
                "Vetro Personal", "Subscription", "Free", "Lifetime", "Upgrade", "Restore",
                "Legal", "Terms of Use", "Privacy Policy"
            ]
        ),
        SettingsRow(
            destination: .diagnostics,
            section: .account,
            title: "Diagnostics",
            subtitle: nil,
            systemImage: "waveform.path.ecg",
            tint: .orange,
            keywords: ["Mode", "Video Decoder", "Frames", "Protocol", "Connection"]
        ),
        SettingsRow(
            destination: .about,
            section: .account,
            title: "About",
            subtitle: nil,
            systemImage: "info.circle.fill",
            tint: .gray,
            keywords: ["Version", "Build", "Licenses", "Licences", "Third-Party", "Notices", "Open Source"]
        )
    ]

    static func settingsSearch(_ query: String) -> [SettingsRow] {
        let needle = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !needle.isEmpty else {
            return allRows
        }
        return allRows.filter { row in
            let candidates = [row.title] + (row.subtitle.map { [$0] } ?? []) + row.keywords
            return candidates.contains {
                String(localized: $0).localizedStandardContains(needle) || $0.key.localizedStandardContains(needle)
            }
        }
    }

    static func emptyMessage(for query: String) -> LocalizedStringResource {
        let needle = query.trimmingCharacters(in: .whitespacesAndNewlines)
        return "No Results for “\(needle)”"
    }
}
