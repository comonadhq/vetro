import Foundation
import SwiftUI
import Testing
#if os(iOS)
    @testable import VetroClient
#else
    @testable import VetroHost
#endif

@Suite("Brand tokens in both apps")
struct BrandTokensTests {
    private static let tokens: [String: any KeyPath<KitPalette, KitTone> & Sendable] = [
        "canvas": \.canvas,
        "card": \.card,
        "divider": \.divider,
        "badge": \.badge,
        "barButton": \.barButton,
        "textPrimary": \.textPrimary,
        "textBarGlyph": \.textBarGlyph,
        "textSecondary": \.textSecondary,
        "textBadge": \.textBadge,
        "textAction": \.textAction,
        "textConsent": \.textConsent,
        "textReady": \.textReady,
        "textCaution": \.textCaution,
        "textDestructive": \.textDestructive
    ]

    @Test("Each color of the app is the color of the brand table, and no row is missing [control:brand-tokens]")
    func tokensMatchTheBrandTable() throws {
        let table = try Self.brandTable()

        #expect(Set(table.keys) == Set(Self.tokens.keys))
        for (name, tone) in table {
            let token = try #require(Self.tokens[name])
            #expect(KitPalette.standard[keyPath: token] == tone, "\(name)")
        }
    }

    @Test(
        "The system draws its own menus and buttons in the Cobalt of Vetro [control:brand-system-colors]",
        arguments: KitAppearance.allCases
    )
    func accentColorIsCobalt(appearance: KitAppearance) throws {
        let accent = try #require(Self.assetColor(named: "AccentColor", in: appearance))

        #if os(iOS)
            let plugIns = try #require(Bundle.main.builtInPlugInsURL)
            let widgets = try #require(Bundle(url: plugIns.appending(path: "VetroWidgets.appex")))
            let widgetAccent = try #require(Self.assetColor(named: "AccentColor", of: widgets, in: appearance))
            #expect(accent == KitTone.action.rgb(in: appearance))
            #expect(widgetAccent == accent)
        #else
            #expect(accent == KitRGB(hex: KitButtonFill.action.hex()))
        #endif
    }

    #if os(iOS)
        @Test(
            "The first moment of the app has the color of its first page [control:brand-launch-color]",
            arguments: KitAppearance.allCases
        )
        func launchColorIsTheCanvas(appearance: KitAppearance) throws {
            let launch = try #require(Bundle.main.object(forInfoDictionaryKey: "UILaunchScreen") as? [String: Any])
            let name = try #require(launch["UIColorName"] as? String)
            let color = try #require(Self.assetColor(named: name, in: appearance))

            #expect(color == KitPalette.standard.canvas.rgb(in: appearance))
        }
    #endif

    private static func brandTable() throws -> [String: KitTone] {
        let guide = URL(filePath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appending(path: "docs/brand.md")
        let row = /^\| (?<names>`text\w+`(?:, `\w+`)*|`\w+`) \| `#(?<light>[0-9A-F]{6})` \| `#(?<dark>[0-9A-F]{6})` \|/
        var table: [String: KitTone] = [:]
        for line in try String(contentsOf: guide, encoding: .utf8).split(separator: "\n") {
            guard let match = line.firstMatch(of: row),
                  let light = UInt32(match.light, radix: 16),
                  let dark = UInt32(match.dark, radix: 16)
            else {
                continue
            }
            for name in match.names.matches(of: /\w+/) {
                table[String(name.output)] = KitTone(light: light, dark: dark)
            }
        }
        return table
    }

    private static func assetColor(
        named name: String,
        of bundle: Bundle = .main,
        in appearance: KitAppearance
    ) -> KitRGB? {
        var red: CGFloat = 0
        var green: CGFloat = 0
        var blue: CGFloat = 0
        #if os(iOS)
            let traits = UITraitCollection(userInterfaceStyle: appearance == .dark ? .dark : .light)
            guard let color = UIColor(named: name, in: bundle, compatibleWith: traits),
                  color.resolvedColor(with: traits).getRed(&red, green: &green, blue: &blue, alpha: nil)
            else {
                return nil
            }
        #else
            var resolved: NSColor?
            NSAppearance(named: appearance == .dark ? .darkAqua : .aqua)?.performAsCurrentDrawingAppearance {
                resolved = NSColor(named: name, bundle: bundle)?.usingColorSpace(.sRGB)
            }
            guard let resolved else {
                return nil
            }
            resolved.getRed(&red, green: &green, blue: &blue, alpha: nil)
        #endif
        let channels = [red, green, blue].map { UInt32(($0 * 255).rounded()) }
        return KitRGB(hex: channels.reduce(0) { $0 << 8 | $1 })
    }
}
