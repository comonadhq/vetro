import CoreProtocol
import SwiftUI
import Testing
@testable import VetroClient

@MainActor
@Suite("Rows of a text that a person approves", .serialized, .timeLimit(.minutes(1)))
struct ApprovalExactLineTests {
    @Test("Hidden characters and unusual signs meet text contrast on the folder and command backgrounds")
    func highlightedCharacters() throws {
        let text = ApprovalExactLine(line: ShownText("a\u{200B}b—c").lines[0]).exactText
        let colored = text.runs.filter { $0.foregroundColor != nil }
        #expect(colored.count == 2)
        #expect(colored.filter { $0.underlineStyle == .single }.count == 1)
        for appearance in KitAppearance.allCases {
            var environment = EnvironmentValues()
            environment.colorScheme = appearance == .dark ? .dark : .light
            for run in colored {
                let color = try #require(run.foregroundColor).resolve(in: environment)
                let rgb = [color.red, color.green, color.blue].reduce(UInt32(0)) {
                    $0 << 8 | UInt32(clamping: Int(($1 * 255).rounded()))
                }
                for surface in [KitPalette.standard.card, KitPalette.standard.canvas] {
                    let ratio = KitContrast.ratio(KitRGB(hex: rgb), surface.rgb(in: appearance))
                    #expect(ratio >= KitContrast.minimumTextRatio)
                }
            }
        }
    }

    private static let command = "swift test --filter ApprovalLedgerTests --skip-build -Xswiftc -warnings-as-errors"

    @Test("A row ends only after a space, so no option breaks [control:approval-command-words]")
    func rowsEndAfterASpace() async throws {
        for width in stride(from: CGFloat(200), through: 380, by: 36) {
            let rows = try await rows(of: Self.command, width: width)
            #expect(rows.count > 1)
            #expect(rows.joined() == Self.command.replacing(" ", with: "·"))
            #expect(rows.dropLast().allSatisfy { $0.hasSuffix("·") }, "\(width) \(rows)")
        }
    }

    @Test("Only a word that is longer than a row breaks inside [control:approval-command-long-word]")
    func onlyALongWordBreaks() async throws {
        let word = "https://example.com/" + String(repeating: "a-very/long.path_", count: 4) + "setup.sh"
        let rows = try await rows(of: "curl -fsSL \(word) -o /tmp/setup.sh", width: 240)

        #expect(rows.joined() == "curl·-fsSL·\(word)·-o·/tmp/setup.sh")
        for (row, next) in zip(rows, rows.dropFirst()) where !row.hasSuffix("·") {
            #expect(word.contains(row) && word.contains(next.prefix { $0 != "·" }), "\(rows)")
        }
    }

    @Test("The signs for the rows are only in the view, and a hidden sign still shows [control:approval-command-signs]")
    func hiddenSignsStillShow() async throws {
        let line = ShownText("a\u{200B}b\u{2060}c d").lines[0]

        #expect(line.spoken == "a⟨U+200B⟩b⟨U+2060⟩c d")
        #expect(try await rows(of: "a\u{200B}b\u{2060}c d", width: 380) == ["a⟨U+200B⟩b⟨U+2060⟩c·d"])
        let plain = try await width(of: "warnings-as-errors")
        let mono = UIFont.monospacedSystemFont(
            ofSize: UIFont.preferredFont(forTextStyle: .subheadline).pointSize, weight: .regular
        )
        let letter = ("a" as NSString).size(withAttributes: [.font: mono]).width
        #expect(abs(plain - letter * 18) <= 1, "\(plain) and \(letter * 18)")
    }

    private func rows(of text: String, width: CGFloat) async throws -> [String] {
        let line = ApprovalExactLine(line: ShownText(text).lines[0])
        let signs = Array(String(line.exactText.characters).utf16)
        return try await layout(of: line, width: width).map { row in
            let first = row.min() ?? 0
            let kept = signs[first ... (row.max() ?? first)].filter { !Self.unseen.contains($0) }
            return String(decoding: kept, as: UTF16.self)
        }
    }

    private func width(of text: String) async throws -> CGFloat {
        let line = ApprovalExactLine(line: ShownText(text).lines[0])
        let found = FoundRows()
        try await show(line, width: 380, in: found)
        return found.widths.reduce(0, +)
    }

    private func layout(of line: ApprovalExactLine, width: CGFloat) async throws -> [[Int]] {
        let found = FoundRows()
        try await show(line, width: width, in: found)
        return found.rows
    }

    private func show(_ line: ApprovalExactLine, width: CGFloat, in found: FoundRows) async throws {
        let view = line
            .environment(\.dynamicTypeSize, .large)
            .frame(width: width)
            .overlayPreferenceValue(Text.LayoutKey.self) { layouts in
                found.taking(layouts.map(\.layout))
            }
        try await TestWindowLease.withWindow(frame: CGRect(x: 0, y: 0, width: 402, height: 300)) { window in
            window.rootViewController = UIHostingController(rootView: view)
            window.makeKeyAndVisible()
            window.layoutIfNeeded()
            try await waitForClientCondition(label: "the rows") { !found.rows.isEmpty }
        }
    }

    private static let unseen: Set<UInt16> = [0x202D, 0x202C, 0x200B, 0x2060]
}

@MainActor
private final class FoundRows {
    private(set) var rows: [[Int]] = []
    private(set) var widths: [CGFloat] = []

    func taking(_ layouts: [Text.Layout]) -> Color {
        let lines = layouts.flatMap { Array($0) }
        let indices = lines.map { $0.flatMap(\.characterIndices) }
        if let start = indices.joined().min() {
            rows = indices.map { $0.map { start.distance(to: $0) } }
            widths = lines.map(\.typographicBounds.width)
        }
        return .clear
    }
}
