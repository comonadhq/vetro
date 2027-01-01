import CoreProtocol
import SwiftUI

struct CleanupGroupSections: View {
    static let notScannedID = "cleanup.noAccess"

    let model: CleanupModel
    let toggle: (CleanupGroupKind) -> Void
    let open: (CleanupGroupKind) -> Void
    let isReasonFocused: AccessibilityFocusState<Bool>.Binding

    var body: some View {
        ForEach(CleanupSection.allCases) { section in
            let groups = model.shownGroups.filter { CleanupSection($0.kind) == section }
            if !groups.isEmpty {
                KitSection(header: section.title, footer: section.footer) {
                    ForEach(groups, id: \.kind) { group in
                        row(group.kind)
                    }
                }
                .transition(.opacity)
            }
        }
        if !model.kindsWithNoAccess.isEmpty {
            KitSection(
                header: "Not Scanned",
                footer: """
                On the Mac, open Vetro, Settings, Permissions and allow Full Disk Access. \
                macOS can then close Vetro and end the Session.
                """
            ) {
                KitRow(
                    verbatimTitle: CleanupCopy.names(of: model.kindsWithNoAccess),
                    subtitle: "Needs Full Disk Access"
                )
                .accessibilityElement(children: .combine)
                .accessibilityFocused(isReasonFocused)
            }
            .id(Self.notScannedID)
        }
        if !model.kindsLeftOut.isEmpty {
            KitSection(header: "Not Scanned") {
                KitRow(verbatimTitle: CleanupCopy.names(of: model.kindsLeftOut))
            }
        }
    }

    private func row(_ kind: CleanupGroupKind) -> some View {
        let findings = model.findings(of: kind)
        let hasItems = findings?.items.isEmpty == false
        let mark = model.mark(of: kind)
        let needsPersonalChoice = !kind.takesWholeGroup && mark == .off
        return KitCheckRow(
            title: Text(CleanupCopy.name(of: kind)),
            size: hasItems ? CleanupCopy.size(of: kind, in: model) : nil,
            subtitle: hasItems
                ? Text(CleanupCopy.loss(of: kind))
                : Text("\(findings?.skippedCount ?? 0) items stay on the Mac."),
            mark: hasItems && !needsPersonalChoice ? mark : nil,
            toggle: { toggle(kind) },
            open: { open(kind) }
        )
        .disabled(model.phase == .tooOld)
        .accessibilityIdentifier("cleanup.group.\(kind.rawValue)")
    }
}

struct CleanupResultSections: View {
    let result: CleanupResult
    let open: (CleanupGroupKind) -> Void

    var body: some View {
        let deleted = result.groups.filter { $0.kind.ending == .deleted }
        if !deleted.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                card(deleted, header: nil, footer: result.freeSpace)
                if result.isSpaceLate {
                    KitFooter(text: "macOS can take some time to free all of this space.")
                }
            }
        }
        card(
            result.groups.filter { $0.kind.ending == .movedToTrash },
            header: result.movedOnly ? nil : "Moved to the Trash",
            footer: "These files use disk space until you empty the Trash."
        )
    }

    @ViewBuilder
    private func card(
        _ groups: [CleanupGroupResult],
        header: LocalizedStringResource?,
        footer: LocalizedStringResource?
    ) -> some View {
        if !groups.isEmpty {
            KitSection(header: header, footer: footer) {
                ForEach(groups, id: \.kind) { group in
                    KitCheckRow(
                        title: Text(CleanupCopy.name(of: group.kind)),
                        size: Text(verbatim: CleanupCopy.bytes(group.removedBytes)),
                        subtitle: group.keptCount == 0 ? nil : Text("\(group.keptCount) items stay on the Mac."),
                        open: group.kept.isEmpty ? nil : { open(group.kind) }
                    )
                }
            }
        }
    }
}
