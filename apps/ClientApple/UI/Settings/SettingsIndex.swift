import Foundation
import SwiftUI

enum SettingsDestination: String, CaseIterable, Hashable, Identifiable, Sendable {
    case macs
    case tailscale
    case general
    case keyboardTrackpad
    case security
    case plan
    case diagnostics
    case about

    var id: Self {
        self
    }

    var pageTitle: String {
        switch self {
        case .macs: "Macs"
        case .tailscale: "Tailscale"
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
    let title: String
    let subtitle: String?
    let systemImage: String
    let tint: KitTint
    let keywords: [String]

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

    var title: String {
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

struct OpenSourceLicenseEntry: Equatable, Identifiable, Sendable {
    let id: String
    let name: String
    let license: String
    let notice: String
}

struct AboutSettingsContent: Equatable, Sendable {
    let version: String
    let build: String
    let buildMode: String
    let licenses: [OpenSourceLicenseEntry]

    init(version: String, build: String, buildMode: String) {
        self.version = version
        self.build = build
        self.buildMode = buildMode
        licenses = Self.defaultLicenses
    }

    static func live(bundle: Bundle = .main) -> Self {
        let version = bundle.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0.2.0"
        let build = bundle.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "1"
        return Self(version: version, build: build, buildMode: ClientRuntimeInfo.statusSummary)
    }

    var allVisibleStrings: [String] {
        [version, build, buildMode] + licenses.flatMap { [$0.name, $0.license, $0.notice] }
    }

    private static let defaultLicenses: [OpenSourceLicenseEntry] = [
        OpenSourceLicenseEntry(
            id: "vetro",
            name: "Vetro",
            license: "MIT License",
            notice: "Open-source remote control suite for Mac, iPhone, and iPad."
        ),
        OpenSourceLicenseEntry(
            id: "tailscale-go",
            name: "Tailscale Core",
            license: "BSD 3-Clause License",
            notice: "Embedded peer-to-peer tailnet routing and WireGuard transport."
        ),
        OpenSourceLicenseEntry(
            id: "noise-protocol",
            name: "Noise Protocol Framework",
            license: "Public Domain",
            notice: "End-to-end encrypted IKpsk2 handshake and session transport."
        )
    ]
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
            destination: .general,
            section: .preferences,
            title: "General",
            subtitle: nil,
            systemImage: "gearshape.fill",
            tint: .gray,
            keywords: ["Appearance", "Theme", "Light", "Dark", "System"]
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
            keywords: ["App Lock", "Face ID", "Touch ID", "Optic ID", "Privacy", "Biometry"]
        ),
        SettingsRow(
            destination: .plan,
            section: .account,
            title: "Plan",
            subtitle: nil,
            systemImage: "sparkles",
            tint: .purple,
            keywords: ["Vetro Personal", "Subscription", "Free", "Lifetime", "Upgrade", "Restore"]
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
            keywords: ["Version", "Build", "Licenses", "Open Source"]
        )
    ]

    static func settingsSearch(_ query: String) -> [SettingsRow] {
        let needle = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !needle.isEmpty else {
            return allRows
        }
        return allRows.filter { row in
            ([row.title] + (row.subtitle.map { [$0] } ?? []) + row.keywords)
                .contains { $0.localizedStandardContains(needle) }
        }
    }

    static func emptyMessage(for query: String) -> String {
        let needle = query.trimmingCharacters(in: .whitespacesAndNewlines)
        return "No Results for “\(needle)”"
    }
}
