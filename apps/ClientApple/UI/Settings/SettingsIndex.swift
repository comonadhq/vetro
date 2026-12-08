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
    let licenseText: String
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
        [version, build, buildMode] + licenses.flatMap { [$0.name, $0.license, $0.notice, $0.licenseText] }
    }

    private static let defaultLicenses: [OpenSourceLicenseEntry] = [
        OpenSourceLicenseEntry(
            id: "vetro",
            name: "Vetro",
            license: "MIT License",
            notice: "Open-source remote control suite for Mac, iPhone, and iPad.",
            licenseText: """
            MIT License

            Copyright (c) 2026 Comonad Limited

            Permission is hereby granted, free of charge, to any person obtaining a copy \
            of this software and associated documentation files (the "Software"), to deal \
            in the Software without restriction, including without limitation the rights \
            to use, copy, modify, merge, publish, distribute, sublicense, and/or sell \
            copies of the Software, and to permit persons to whom the Software is \
            furnished to do so, subject to the following conditions:

            The above copyright notice and this permission notice shall be included in all \
            copies or substantial portions of the Software.

            THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR \
            IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY, \
            FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE \
            AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER \
            LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM, \
            OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE \
            SOFTWARE.
            """
        ),
        OpenSourceLicenseEntry(
            id: "tailscale-go",
            name: "Tailscale Core",
            license: "BSD 3-Clause License",
            notice: "Embedded peer-to-peer tailnet routing and WireGuard transport.",
            licenseText: """
            BSD 3-Clause License

            Copyright (c) 2020 Tailscale Inc & contributors.

            Redistribution and use in source and binary forms, with or without \
            modification, are permitted provided that the following conditions are met:

            1. Redistributions of source code must retain the above copyright notice, this \
            list of conditions and the following disclaimer.

            2. Redistributions in binary form must reproduce the above copyright notice, \
            this list of conditions and the following disclaimer in the documentation \
            and/or other materials provided with the distribution.

            3. Neither the name of the copyright holder nor the names of its \
            contributors may be used to endorse or promote products derived from \
            this software without specific prior written permission.

            THIS SOFTWARE IS PROVIDED BY THE COPYRIGHT HOLDERS AND CONTRIBUTORS "AS IS" \
            AND ANY EXPRESS OR IMPLIED WARRANTIES, INCLUDING, BUT NOT LIMITED TO, THE \
            IMPLIED WARRANTIES OF MERCHANTABILITY AND FITNESS FOR A PARTICULAR PURPOSE ARE \
            DISCLAIMED. IN NO EVENT SHALL THE COPYRIGHT HOLDER OR CONTRIBUTORS BE LIABLE \
            FOR ANY DIRECT, INDIRECT, INCIDENTAL, SPECIAL, EXEMPLARY, OR CONSEQUENTIAL \
            DAMAGES (INCLUDING, BUT NOT LIMITED TO, PROCUREMENT OF SUBSTITUTE GOODS OR \
            SERVICES; LOSS OF USE, DATA, OR PROFITS; OR BUSINESS INTERRUPTION) HOWEVER \
            CAUSED AND ON ANY THEORY OF LIABILITY, WHETHER IN CONTRACT, STRICT LIABILITY, \
            OR TORT (INCLUDING NEGLIGENCE OR OTHERWISE) ARISING IN ANY WAY OUT OF THE USE \
            OF THIS SOFTWARE, EVEN IF ADVISED OF THE POSSIBILITY OF SUCH DAMAGE.
            """
        ),
        OpenSourceLicenseEntry(
            id: "noise-protocol",
            name: "Noise Protocol Framework",
            license: "Public Domain",
            notice: "End-to-end encrypted IKpsk2 handshake and session transport.",
            licenseText: """
            Public Domain

            The Noise Protocol Framework specification is placed in the public domain \
            by Trevor Perrin and contributors.

            Vetro implements the Noise_IKpsk2 handshake and session transport cipher \
            using Apple CryptoKit primitives.
            """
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
            keywords: ["Input Check", "Pointer", "Scroll", "Shortcuts", "Gestures", "Trackpad", "Dictation"]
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
