import AskEngine
import CoreProtocol
import SwiftUI

private let palette = KitPalette.standard

struct DesktopMenuResults: View {
    let matches: MenuMatches
    let readOnly: Bool
    let review: (MenuCommandMatch) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            Text(readOnly ? "Menu locations and shortcuts" : "Choose a command to review")
                .foregroundStyle(palette.textSecondary.color)
            ForEach(matches.rows) { row in
                if readOnly || !row.isAvailable || AskFinder.requiresManualMenu(row.command) {
                    label(row)
                } else {
                    Button { review(row) } label: {
                        label(row)
                    }
                    .buttonStyle(.plain)
                    .accessibilityHint("Review this command before running it.")
                }
            }
            if matches.hasMore {
                Text("There are more matches. Use a longer menu name to narrow the list.")
                    .foregroundStyle(palette.textSecondary.color)
            }
        }
    }

    private func label(_ row: MenuCommandMatch) -> some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: row.command.title).font(.body.weight(.medium))
                Text(verbatim: row.command.menuPath).font(.callout).foregroundStyle(palette.textSecondary.color)
            }
            Spacer()
            if !row.isAvailable {
                Text("Unavailable").font(.caption).foregroundStyle(palette.textSecondary.color)
            } else if AskFinder.requiresManualMenu(row.command) {
                Text("Use in app").font(.caption).foregroundStyle(palette.textSecondary.color)
            } else if let shortcut = row.shortcut {
                Text(verbatim: shortcut.legend)
                    .font(.body.monospaced())
                    .accessibilityLabel(Text(verbatim: shortcut.spokenName))
            }
            if row.isAvailable, !readOnly, !AskFinder.requiresManualMenu(row.command) {
                Image(systemName: "chevron.right").font(.caption).foregroundStyle(palette.textSecondary.color)
            }
        }
        .padding(10)
        .background(palette.badge.color.opacity(0.55), in: .rect(cornerRadius: KitRadius.inner))
        .accessibilityElement(children: .combine)
    }
}
