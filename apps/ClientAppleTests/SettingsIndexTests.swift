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
            .cloudflare,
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

        let cloudflareMatches = SettingsIndex.settingsSearch("cloudflare")
        #expect(cloudflareMatches.map(\.destination) == [.cloudflare])

        let dualWSSMatches = SettingsIndex.settingsSearch("dual-wss")
        #expect(dualWSSMatches.map(\.destination) == [.cloudflare])

        let noticeMatches = SettingsIndex.settingsSearch("notices")
        #expect(noticeMatches.map(\.destination) == [.about])

        let emptyMatches = SettingsIndex.settingsSearch("zzz")
        #expect(emptyMatches.isEmpty)
        let emptyMessage = SettingsIndex.emptyMessage(for: "zzz")
        #expect(emptyMessage.key == "No Results for “%@”")
        #expect(String(localized: emptyMessage) == "No Results for “zzz”")
    }

    @Test("About page contains zero web addresses and all notices contain zero self-build links")
    func aboutHoldsNoWebAddressesOrSelfBuildLinks() {
        let content = AboutSettingsContent(version: "1.0", build: "28", buildMode: "Client ready")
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
        for line in content.allAboutPageStrings {
            let lowered = line.lowercased()
            for token in forbidden {
                #expect(!lowered.contains(token.lowercased()), "Unexpected token \(token) in \(line)")
            }
        }
        #expect(ThirdPartyNoticeAudit.auditAppStoreCopyCompliance(catalog: content.catalog).isEmpty)
    }

    @Test("About bundles copyright notices, conditions, and disclaimers for open-source licenses")
    func aboutBundlesFullLicenseNotices() {
        let content = AboutSettingsContent(version: "1.0", build: "28", buildMode: "Client ready")
        let visible = content.allVisibleStrings.joined(separator: "\n")

        #expect(content.primaryLicenses.count == 2)
        #expect(content.thirdPartyNotices.count >= 27)
        #expect(visible.contains("Copyright (c) 2026 Comonad Limited"))
        #expect(visible.contains("Permission is hereby granted, free of charge"))
        #expect(visible.contains("Copyright (c) 2020 Tailscale Inc & contributors."))
        #expect(visible.contains("Copyright (C) 2017-2023 WireGuard LLC. All Rights Reserved."))
        #expect(visible.contains("Copyright 2009 The Go Authors."))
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
