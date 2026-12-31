import CoreProtocol
import Foundation
import Testing
import TransportCore
@testable import VetroClient

@Suite("Settings Index")
struct SettingsIndexTests {
    @MainActor
    @Test("Settings shows a row only when the row can do something [control:settings-rows]")
    func settingsShowsWhatIsPossible() async throws {
        let phone = try await SessionPhone.start()
        let store = phone.store
        func rows() -> [[SettingsDestination]] {
            SettingsSectionKind.allCases.map { SettingsIndex.rows(in: $0, of: store).map(\.destination) }
        }
        let device: [SettingsDestination] = [.privacy, .keyboardTrackpad, .appearance]
        #expect(store.pairedHosts.count == 2 && !store.alerts.isInThisBuild)
        #expect(rows() == [[.start, .tailscale, .deviceGroups], device, [.plan, .help, .about]])

        store.alerts.receiver = FixtureAlertReceiver()
        await store.removeHost(phone.laptop)
        #expect(rows() == [[.start, .tailscale], [.alerts] + device, [.plan, .help, .about]])

        func hits(_ query: String) -> [String] {
            FunctionResults(query: query, macs: store.pairedHosts, facts: store.functionFacts).all.map(\.id)
        }
        #expect(!store.offersDeviceGroups)
        #expect(!hits("Group").contains("deviceGroups") && !hits("Group").contains("deviceGroupOfMac"))
        store.deviceGroups = [DeviceGroup(id: "home", name: "Home", createdAtUnixSeconds: 0)]
        #expect(hits("Group").contains("deviceGroups") && hits("Group").contains("deviceGroupOfMac"))
        #expect(rows()[0] == [.start, .tailscale, .deviceGroups])
        await phone.stop()
    }

    @Test("Each page of Settings has a row or a page that leads to it [control:settings-pages-reached]")
    func eachPageIsReached() {
        for page in SettingsDestination.allCases {
            let first = sequence(first: page, next: \.parent).reversed().first
            #expect(SettingsIndex.rows.contains { $0.destination == first }, "\(page)")
        }
        #expect(SettingsDestination.allCases.filter { $0.parent != nil } == [.startScreen, .diagnostics])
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
