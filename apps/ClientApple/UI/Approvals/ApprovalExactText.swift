import CoreProtocol
import SwiftUI

private let palette = KitPalette.standard

struct ApprovalExactText: View {
    private let folder: [ShownText.Line]?
    private let command: [ShownText.Line]

    init(folder: String?, text: String) {
        self.folder = folder.map { ShownText($0).lines }
        command = ShownText(text).lines
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if let folder {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Folder")
                        .font(.footnote)
                        .foregroundStyle(palette.textSecondary.color)
                    ForEach(folder) { ApprovalExactLine(line: $0) }
                }
            }
            VStack(alignment: .leading, spacing: 4) {
                ForEach(command) { ApprovalExactLine(line: $0) }
            }
            .padding(12)
            .background(palette.card.color, in: .rect(cornerRadius: KitRadius.inner, style: .continuous))
            .accessibilityElement(children: .contain)
            .accessibilityLabel(folder == nil ? Text("Text to type") : Text("Command to run"))
            .accessibilityIdentifier("approval.command")
        }
    }
}

struct ApprovalExactLine: View {
    private static let withoutHyphens = Locale.Language(identifier: "zxx")
    private static let rowCanEnd = "\u{200B}"
    private static let rowGoesOn = "\u{2060}"

    let line: ShownText.Line

    var body: some View {
        Text(exactText)
            .font(.system(.subheadline, design: .monospaced))
            .typesettingLanguage(Self.withoutHyphens)
            .foregroundStyle(palette.textPrimary.color)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            .environment(\.layoutDirection, .leftToRight)
            .accessibilityLabel(Text(verbatim: line.spoken).speechAlwaysIncludesPunctuation())
    }

    var exactText: AttributedString {
        let leftToRight = "\u{202D}"
        let end = "\u{202C}"
        return line.parts.reduce(AttributedString(leftToRight)) { $0 + Self.piece($1) } + AttributedString(end)
    }

    private static func piece(_ part: ShownText.Part) -> AttributedString {
        let after = part.kind == .space ? rowCanEnd : rowGoesOn
        var piece = AttributedString(part.text.map { "\($0)\(after)" }.joined())
        switch part.kind {
        case .plain:
            break
        case .space:
            piece.foregroundColor = palette.textSecondary.color
        case .sign:
            piece.foregroundColor = palette.textDestructive.color
            piece.underlineStyle = .single
        case .mark:
            piece.foregroundColor = palette.textDestructive.color
        }
        return piece
    }
}
