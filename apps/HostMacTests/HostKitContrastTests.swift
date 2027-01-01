import Testing
@testable import VetroHost

@Suite("Host kit color tokens")
struct HostKitContrastTests {
    @Test("Consent and navigation stay distinct and keep readable white labels while pressed")
    func actionFills() throws {
        #expect(KitButtonRole.prominent.fill == .action)
        #expect(KitButtonRole.consent.fill == .consent)
        for role in [KitButtonRole.prominent, .consent] {
            let fill = try #require(role.fill)
            for pressed in [false, true] {
                let background = KitRGB(hex: fill.hex(pressed: pressed))
                #expect(KitContrast.ratio(KitRGB(hex: 0xFFFFFF), background) >= KitContrast.minimumTextRatio)
            }
        }
    }

    @Test("Each text token reaches 4.5:1 on each of its surfaces in light and dark")
    func eachTextTokenMeetsTextContrast() {
        #expect(KitContrast.failures(in: .standard).isEmpty)
    }

    @MainActor
    @Test("Each text of the Mac app takes its color from the palette [control:host-palette-only]")
    func textsUseThePalette() throws {
        func breaks(_ sources: HostSources) -> [String] {
            sources.files.flatMap { file, source in
                source.split(separator: "\n").filter { line in
                    line.contains(#/foregroundStyle\(\.(?:secondary|tertiary|quaternary|tint|green|red|orange|blue)\)/#)
                        || line.contains("ink: KitTint.") || line.contains("foregroundStyle(KitTint.")
                }
                .map { "\(file): \($0.trimmingCharacters(in: .whitespaces))" }
            }
        }
        let sources = try HostSources.load()
        #expect(breaks(sources).isEmpty, "\(breaks(sources))")
        let planted = sources.adding("Text(\"Done\").foregroundStyle(.green)", to: "Planted.swift")
        #expect(breaks(planted) == ["Planted.swift: Text(\"Done\").foregroundStyle(.green)"])
    }

    @MainActor
    @Test("Each sheet of the Mac app stands on the canvas of the app [control:host-sheet-canvas]")
    func sheetsStandOnTheCanvas() throws {
        let sources = try HostSources.load()
        let sheets = [
            "AskConsentSheet": "AskConsent.swift", "AskSetupGuide": "AskConsent.swift",
            "AskSheet": "AskMicrophoneSheet.swift", "AgentHookSheet": "AgentHookSection.swift",
            "CloudflareSetupSheet": "CloudflareSetupSheet.swift", "DesktopApprovalConsent": "DesktopApprovalRow.swift",
            "DesktopSkillReview": "DesktopSkillRows.swift",
            "HostThirdPartyNoticesSheet": "HostThirdPartyNoticesSheet.swift",
            "PairDeviceSheet": "PairDeviceSheet.swift", "RemoteUnlockSetupSheet": "RemoteUnlockSection.swift",
            "SignInApprovalPromptView": "SignInApprovalPanel.swift",
            "BiometricReconfirmPromptView": "BiometricReconfirmPanel.swift"
        ]
        func hasCanvas(_ sheet: String, in source: String) throws -> Bool {
            let start = try #require(source.range(of: "struct \(sheet)"), "\(sheet)")
            let rest = source[start.upperBound...]
            let nextType = #/\n(?:private\x20)?(?:struct|enum|extension|final\x20class)\x20/#
            let end = rest.firstMatch(of: nextType)?.range.lowerBound
            let own = rest[..<(end ?? rest.endIndex)]
            return own.contains(".kitWindow(") || own.contains("palette.canvas.color)")
        }
        for (sheet, file) in sheets {
            #expect(try hasCanvas(sheet, in: #require(sources.files[file])), "\(sheet)")
        }
        let consent = try #require(sources.files["AskConsent.swift"])
        let first = try #require(consent.range(of: ".kitWindow(width: 560)"))
        #expect(try !hasCanvas("AskConsentSheet", in: consent.replacingCharacters(in: first, with: "")))
    }
}
