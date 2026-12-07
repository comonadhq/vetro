import Foundation
import Testing
@testable import VetroClient

@Suite("Settings Index")
struct SettingsIndexTests {
    @Test("Search keeps matching rows and maps face to App Lock only [control:settings-search-filters-rows]")
    func searchFiltersSettingsRows() {
        let all = SettingsIndex.settingsSearch("")
        #expect(all.map(\.destination) == [
            .macs,
            .tailscale,
            .general,
            .keyboardTrackpad,
            .security,
            .plan,
            .diagnostics,
            .about
        ])

        let faceMatches = SettingsIndex.settingsSearch("face")
        #expect(faceMatches.map(\.destination) == [.security])
        #expect(faceMatches.first?.subtitle == "App Lock")

        let trimmedUpper = SettingsIndex.settingsSearch("  TAILSCALE  ")
        #expect(trimmedUpper.map(\.destination) == [.tailscale])

        let emptyMatches = SettingsIndex.settingsSearch("zzz")
        #expect(emptyMatches.isEmpty)
        #expect(SettingsIndex.emptyMessage(for: "zzz") == "No Results for “zzz”")
    }

    @Test("About content contains zero web addresses and zero self-build links")
    func aboutHoldsNoWebAddresses() {
        let content = AboutSettingsContent(version: "0.2.0", build: "28", buildMode: "Client ready")
        let forbidden = [
            "http://",
            "https://",
            "www.",
            ".com",
            ".co.uk",
            ".org",
            ".io",
            "github",
            "VETRO_DISABLE_BILLING"
        ]
        for line in content.allVisibleStrings {
            let lowered = line.lowercased()
            for token in forbidden {
                #expect(!lowered.contains(token.lowercased()), "Unexpected token \(token) in \(line)")
            }
        }
    }

    @Test("About bundles copyright notices, conditions, and disclaimers for open-source licenses")
    func aboutBundlesFullLicenseNotices() {
        let content = AboutSettingsContent(version: "0.2.0", build: "28", buildMode: "Client ready")
        let visible = content.allVisibleStrings.joined(separator: "\n")

        #expect(visible.contains("Copyright (c) 2026 Comonad Limited"))
        #expect(visible.contains("Permission is hereby granted, free of charge"))
        #expect(visible.contains("Copyright (c) 2020 Tailscale Inc & contributors."))
        #expect(visible.contains("Redistribution and use in source and binary forms"))
        #expect(visible.contains("DISCLAIMED"))
        #expect(visible.contains("public domain"))
    }

    @Test("Appearance preference defaults to system and maps each case to its ColorScheme")
    func appearancePreferenceMapsSchemes() {
        #expect(ClientAppearancePreference.system.colorScheme == nil)
        #expect(ClientAppearancePreference.light.colorScheme == .light)
        #expect(ClientAppearancePreference.dark.colorScheme == .dark)
    }
}
