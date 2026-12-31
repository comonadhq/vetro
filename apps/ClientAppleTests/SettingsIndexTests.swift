import Foundation
import Testing
@testable import VetroClient

@Suite("Settings Index")
struct SettingsIndexTests {
    @Test("Settings has nine rows in three cards [control:settings-rows]")
    func settingsHasNineRows() {
        #expect(SettingsIndex.rows.map(\.destination) == [
            .tailscale, .deviceGroups, .general, .start, .keyboardTrackpad, .privacy, .plan, .diagnostics, .about
        ])
        #expect(SettingsIndex.rows.map(\.destination) == SettingsDestination.allCases)
        #expect(SettingsSectionKind.allCases.map { kind in SettingsIndex.rows.filter { $0.section == kind }.count }
            == [2, 4, 3])
    }

    @Test("About shows no word of a builder [control:settings-about-plain]")
    func aboutHasNoBuilderWords() async throws {
        let content = AboutSettingsContent(version: "1.0", build: "28")
        let text = try await recognizeRenderedLines(
            in: AboutSettingsView(content: content),
            size: CGSize(width: 402, height: 874),
            style: .light
        ).map(\.text).joined(separator: " ")
        #expect(text.contains("Version 1.0 (28)"))
        #expect(!text.contains("Mode") && !text.contains(".py"))
    }

    @Test("About page contains zero web addresses")
    func aboutHoldsNoWebAddressesOrSelfBuildLinks() {
        let content = AboutSettingsContent(version: "1.0", build: "28")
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
    }

    @Test("About bundles copyright notices, conditions, and disclaimers for open-source licenses")
    func aboutBundlesFullLicenseNotices() {
        let content = AboutSettingsContent(version: "1.0", build: "28")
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
}
