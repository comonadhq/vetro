import CoreProtocol
import Foundation
import NetworkAdapters
import Testing
@testable import VetroClient

@Suite("Client String Catalog Compliance")
struct StringCatalogTests {
    static let expectedLanguages = [
        "en-GB",
        "zh-Hans",
        "ja",
        "ko",
        "de",
        "fr",
        "es",
        "pt-BR",
        "it"
    ]

    @Test("Bundle declares en-GB development language and 9 CFBundleLocalizations [control:client-string-catalog]")
    func bundleDeclaresNineLanguagesAndCatalogsPassAudit() throws {
        let devRegion = Bundle.main.object(forInfoDictionaryKey: "CFBundleDevelopmentRegion") as? String
        #expect(devRegion == "en-GB")

        let bundleLocalizations = try #require(
            Bundle.main.object(forInfoDictionaryKey: "CFBundleLocalizations") as? [String]
        )
        #expect(bundleLocalizations == Self.expectedLanguages)

        let repoRoot = repositoryRootURL()
        let localizableURL = repoRoot.appendingPathComponent("apps/ClientApple/Localizable.xcstrings")
        let infoPlistCatalogURL = repoRoot.appendingPathComponent("apps/ClientApple/InfoPlist.xcstrings")
        let infoPlistURL = repoRoot.appendingPathComponent("apps/ClientApple/Info.plist")

        let localizable = try StringCatalogFile.load(from: localizableURL)
        let infoPlistCatalog = try StringCatalogFile.load(from: infoPlistCatalogURL)
        #expect(!localizable.strings.isEmpty)

        let localizableViolations = StringCatalogAudit.audit(
            catalog: localizable,
            requiredLanguages: bundleLocalizations,
            expectedSourceLanguage: "en-GB"
        )
        #expect(localizableViolations.isEmpty, "Localizable.xcstrings violations: \(localizableViolations)")

        let usageDescriptions = try loadUsageDescriptions(from: infoPlistURL)
        #expect(usageDescriptions.keys.contains("NSCameraUsageDescription"))
        #expect(usageDescriptions.keys.contains("NSFaceIDUsageDescription"))
        #expect(usageDescriptions.keys.contains("NSLocalNetworkUsageDescription"))
        #expect(usageDescriptions.keys.contains("NSMicrophoneUsageDescription"))

        let infoPlistViolations = StringCatalogAudit.audit(
            catalog: infoPlistCatalog,
            requiredLanguages: bundleLocalizations,
            expectedSourceLanguage: "en-GB",
            requiredKeys: Array(usageDescriptions.keys).sorted()
        )
        #expect(infoPlistViolations.isEmpty, "InfoPlist.xcstrings violations: \(infoPlistViolations)")

        for (key, plistValue) in usageDescriptions {
            let catalogValue = infoPlistCatalog.strings[key]?.localizations?["en-GB"]?.stringUnit?.value
            #expect(catalogValue == plistValue, "InfoPlist.xcstrings en-GB value for \(key) differs from Info.plist")
        }

        for language in bundleLocalizations {
            let lprojPath = Bundle.main.path(forResource: language, ofType: "lproj")
            #expect(lprojPath != nil, "Missing compiled \(language).lproj in VetroClient bundle")
        }
    }

    @Test("Every unlock notice, gesture guide, and accessibility key exists in Localizable.xcstrings")
    @MainActor
    func coreModelKeysExistInLocalizableCatalog() throws {
        let localizableURL = repositoryRootURL().appendingPathComponent("apps/ClientApple/Localizable.xcstrings")
        let localizable = try StringCatalogFile.load(from: localizableURL)

        var keys: [String] = []
        keys.append(contentsOf: UnlockActionStatus.allCases.map { WorkspaceStore.macUnlockNotice(for: $0).key })
        keys.append(contentsOf: TouchGestureCategory.allCases.map(\.title.key))
        keys.append(
            contentsOf: TouchGestureCatalog.allEntries.flatMap {
                [$0.title.key, $0.gesture.key, $0.detail.key, $0.spokenLabel.key]
            }
        )
        keys.append(contentsOf: [
            ControlRefusal.text.key,
            WorkspaceAccessibilityCopy.trackpadLabel.key,
            WorkspaceAccessibilityCopy.videoSurfaceLabel(hostName: "Studio Mac").key,
            WorkspaceAccessibilityCopy.videoSurfaceValue(hasRenderedFrame: false, isRelativeTrackpadModeActive: false)
                .key,
            WorkspaceAccessibilityCopy.videoSurfaceValue(hasRenderedFrame: true, isRelativeTrackpadModeActive: false)
                .key,
            WorkspaceAccessibilityCopy.videoSurfaceValue(hasRenderedFrame: true, isRelativeTrackpadModeActive: true)
                .key,
            WorkspaceAccessibilityCopy.videoSurfaceHint(
                isInputEnabled: true, isRelativeTrackpadModeActive: false, rules: .content
            ).key,
            WorkspaceAccessibilityCopy.videoSurfaceHint(
                isInputEnabled: true, isRelativeTrackpadModeActive: true, rules: .content
            ).key,
            WorkspaceAccessibilityCopy.trackpadHint(isInputEnabled: true).key,
            WorkspaceAccessibilityCopy.dictationHint(isInputEnabled: true, isActive: false).key,
            WorkspaceAccessibilityCopy.dictationHint(isInputEnabled: true, isActive: true).key,
            MacKeyboardKeyFace(role: .function).spokenName.key,
            MacKeyboardKeyFace(role: .dictation).spokenName.key,
            ClientLegalLinks.sectionTitle.key
        ])
        keys.append(contentsOf: ClientLegalLinks.upgradeSheetLinks.map(\.title.key))
        keys.append(contentsOf: MacTextSize.allCases.map(\.title.key))
        keys.append(contentsOf: VetroFunction.textsInTheMainTable.map(\.key))
        keys.append(contentsOf: KeyFeedback.allCases.map(\.title.key))
        keys.append(contentsOf: [TrackingSpeedCard.doneTitle.key, TrackingSpeedCard.sentence.key])
        keys.append(contentsOf: [DragLockCue.ready, .locked].compactMap(\.spokenValue?.key))
        keys.append(contentsOf: SystemAction.allCases.map { MacKeyboardKeyFace(role: .system($0)).spokenName.key })
        keys.append(
            contentsOf: MacKeyboardView.Layer.allCases
                .flatMap { MacKeyboardView.layout(.block, layer: $0) }
                .flatMap(\.rows).flatMap(\.self)
                .map { MacKeyboardKeyFace(role: $0.role) }
                .filter { $0.systemImage != nil }
                .map(\.spokenName.key)
        )

        let blocks: [FunctionBlock] = [
            .needsSession, .needsNoSession, .needsPlan, .olderMacApp, .macIsAwake, .noWakeAddress,
            .noGroups,
            .noVetroDisplay, .vetroDisplayNotShown, .oneTextSize, .noBiometry, .macIsUnlocked,
            .onlyOnIPhone,
            .unlockIsOff(.turnOnRemoteUnlock), .noRoomToSplit, .fileIsOnItsWay, .hasFullPlan,
            .simulatorNotInFront, .needsNewerXcode, .onlyOnIPad
        ] + InputBlockReason.allCases.map { .macRefuses($0) }
        keys.append(contentsOf: blocks.flatMap { [$0.reason.key, $0.nextStep.key] })

        for key in keys {
            #expect(localizable.strings[key] != nil, "Missing Localizable.xcstrings entry for model key: \(key)")
        }
    }

    private func loadUsageDescriptions(from infoPlistURL: URL) throws -> [String: String] {
        let data = try Data(contentsOf: infoPlistURL)
        let plist = try #require(
            PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any]
        )
        var descriptions: [String: String] = [:]
        for (key, value) in plist where key.hasSuffix("UsageDescription") {
            if let text = value as? String {
                descriptions[key] = text
            }
        }
        return descriptions
    }

    private func repositoryRootURL() -> URL {
        URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
    }
}

private extension VetroFunction {
    static var textsInTheMainTable: [LocalizedStringResource] {
        all.flatMap { [$0.title, $0.sentence] + $0.words }.filter { $0.table == nil }
    }
}
