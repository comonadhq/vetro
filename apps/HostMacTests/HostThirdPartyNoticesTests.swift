import Foundation
import NetworkAdapters
import SwiftUI
import Testing
@testable import VetroHost

@Suite("Host Third-Party Notices")
struct HostThirdPartyNoticesTests {
    @Test(
        "Bundled Host notices match repo catalog, Sparkle, and cloudflared [control:host-third-party-notices]"
    )
    func bundledHostNoticesMatchEmbeddedSparkleAndPinnedCloudflared() throws {
        let catalog = try HostThirdPartyNoticeCatalog.load(from: .main)
        let repoRoot = repositoryRootURL()
        let repoData = try Data(
            contentsOf: repoRoot.appendingPathComponent("apps/HostMac/Resources/ThirdPartyNotices.json")
        )
        let repoCatalog = try JSONDecoder().decode(HostThirdPartyNoticeCatalog.self, from: repoData)
        #expect(catalog == repoCatalog)

        let embeddedSparkleVersion = try readEmbeddedSparkleVersion()
        let cloudflaredVersion = CloudflaredBinaryArtifact.pinnedDefault().version

        #expect(catalog.primaryEntries.map(\.id) == ["vetro-for-mac", "noise-protocol"])
        #expect(catalog.linkedGoModuleCount == 30)
        let methods = try #require(catalog.entries.first { $0.id == "local-assistant-methods" })
        #expect(methods.licenseText.contains("Copyright (c) 2026 Kamil Pyć"))
        #expect(methods.licenseText.contains("shall be included in all"))
        #expect(catalog.thirdPartyEntries.contains { $0.id == "go-runtime" && $0.version == catalog.goVersion })
        for name in ["llama", "whisper"] {
            let runtime = try #require(catalog.thirdPartyEntries.first { $0.id == name })
            #expect(runtime.licenseText.contains("The ggml authors"))
            #expect(runtime.licenseText.contains("shall be included in all"))
            let binary = try #require(Bundle.main.privateFrameworksURL?.appending(path: "\(name).framework/\(name)"))
            #expect(FileManager.default.isExecutableFile(atPath: binary.path))
        }
        #expect(catalog.thirdPartyEntries.contains { $0.id == "sparkle" && $0.version == embeddedSparkleVersion })
        #expect(catalog.thirdPartyEntries.contains { $0.id == "cloudflared" && $0.version == cloudflaredVersion })
        let qwen = try #require(catalog.thirdPartyEntries.first { $0.id == "qwen3-4b-gguf" })
        #expect(qwen.licenseText.contains("Copyright 2025 Alibaba Cloud"))
        #expect(
            qwen.notice == """
            Qwen3-4B (GGUF), © Alibaba Cloud, Apache License 2.0. \
            Optional model downloaded from Hugging Face when you choose it. \
            Licence: https://huggingface.co/Qwen/Qwen3-4B-GGUF/blob/main/LICENSE
            """
        )
        for darwinOnlyModule in [
            "github.com/coder/websocket",
            "github.com/mitchellh/go-ps",
            "github.com/tailscale/certstore",
            "github.com/tailscale/hujson"
        ] {
            #expect(catalog.thirdPartyEntries.contains { $0.id == darwinOnlyModule })
        }
        #expect(!catalog.entries.contains { $0.id == "github.com/tailscale/web-client-prebuilt" })
    }

    @Test(
        "Host notice filtering and loader obey identity and error boundaries [control:host-notices-laws]"
    )
    func noticeFilteringAndLoaderObeyLaws() throws {
        let catalog = try HostThirdPartyNoticeCatalog.load(from: .main)

        #expect(catalog.filteredEntries(matching: "") == catalog.entries)
        #expect(catalog.filteredEntries(matching: "   \n ") == catalog.entries)

        let sparkleFiltered = catalog.filteredEntries(matching: "sparkle")
        #expect(sparkleFiltered.map(\.id) == ["sparkle"])
        #expect(
            HostThirdPartyNoticeCatalog(
                schemaVersion: catalog.schemaVersion,
                goVersion: catalog.goVersion,
                entries: sparkleFiltered,
                unlinkedGoModules: []
            ).filteredEntries(matching: "sparkle") == sparkleFiltered
        )

        #expect(catalog.filteredEntries(matching: "cloudflared").map(\.id) == ["cloudflared"])
        #expect(catalog.filteredEntries(matching: "certstore").map(\.id) == ["github.com/tailscale/certstore"])
        #expect(catalog.filteredEntries(matching: "no-matching-license-xyz").isEmpty)

        try verifyLoadErrorBoundaries()
    }

    @Test(
        "Host Settings General pane and notices sheet display notices [control:host-settings-notices-ui]",
        .enabled(if: FullRun.isOn)
    )
    @MainActor
    func hostSettingsDisplaysBundledNoticesCleanly() throws {
        let catalog = try HostThirdPartyNoticeCatalog.load(from: .main)
        let generalLabels = [
            "Vetro for Mac v1.0.0",
            "Open-Source Licenses",
            "Third-Party Licenses",
            "View Licenses",
            "Privacy Policy",
            "Terms of Use"
        ]
        let sheetLabels = ["Open-Source Licenses", "Sparkle", "Andy Matuschak", "b13368", "cloudflared"]

        let generalText = try visibleText(
            of: PaneFixture.general,
            size: CGSize(width: 880, height: 720),
            expecting: generalLabels
        )
        let sheetText = try visibleText(
            of: HostThirdPartyNoticesSheet(catalog: catalog, initialSelectionID: "sparkle"),
            size: CGSize(width: 780, height: 660),
            expecting: sheetLabels
        )

        for label in generalLabels {
            #expect(generalText.contains(label))
        }
        for label in sheetLabels {
            #expect(sheetText.contains(label))
        }
    }
}

private extension HostThirdPartyNoticesTests {
    func verifyLoadErrorBoundaries() throws {
        let fm = FileManager.default
        let tempDir = fm.temporaryDirectory.appendingPathComponent("host-notices-bundle-\(UUID().uuidString)")
        let emptyDir = tempDir.appendingPathComponent("empty", isDirectory: true)
        let malformedDir = tempDir.appendingPathComponent("malformed", isDirectory: true)
        try fm.createDirectory(at: emptyDir, withIntermediateDirectories: true)
        try fm.createDirectory(at: malformedDir, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: tempDir) }

        let emptyBundle = try #require(Bundle(url: emptyDir))
        #expect(throws: HostThirdPartyNoticeLoadError.resourceMissing) {
            try HostThirdPartyNoticeCatalog.load(from: emptyBundle)
        }

        let malformedURL = malformedDir.appendingPathComponent("ThirdPartyNotices.json")
        try Data("{bad-json".utf8).write(to: malformedURL)
        let malformedBundle = try #require(Bundle(url: malformedDir))
        #expect(throws: HostThirdPartyNoticeLoadError.invalidJSON) {
            try HostThirdPartyNoticeCatalog.load(from: malformedBundle)
        }
    }

    func repositoryRootURL() -> URL {
        URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
    }

    func readEmbeddedSparkleVersion() throws -> String {
        let plistURL = Bundle.main.bundleURL
            .appendingPathComponent("Contents/Frameworks/Sparkle.framework/Resources/Info.plist")
        let data = try Data(contentsOf: plistURL)
        let plist = try #require(
            PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any]
        )
        return try #require(plist["CFBundleShortVersionString"] as? String)
    }
}
