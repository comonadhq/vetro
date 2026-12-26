import CoreProtocol
import SwiftUI

struct CleanupGroupPage: View {
    let kind: CleanupGroupKind
    let model: CleanupModel
    let toggle: (Int?) -> Void

    @KitCheckWidth private var checkWidth

    private struct Row: Identifiable {
        let id: Int
        let item: CleanupItem
    }

    var body: some View {
        if case let .finished(result) = model.phase {
            if let group = result.groups.first(where: { $0.kind == kind }) {
                skippedSection(group.kept, unlisted: Int(group.unlistedKeptCount))
            }
        } else if let findings = model.findings(of: kind) {
            if !findings.items.isEmpty {
                items(findings)
            }
            if findings.skippedCount > 0 {
                skippedSection(findings.skipped, unlisted: Int(findings.unlistedSkippedCount))
            }
        }
    }

    @ViewBuilder
    private func items(_ findings: CleanupFindings) -> some View {
        if !kind.takesWholeGroup {
            KitFooter(text: CleanupCopy.loss(of: kind))
        } else {
            KitCard {
                KitCheckRow(
                    title: Text("All"),
                    size: CleanupCopy.size(of: kind, in: model),
                    subtitle: Text(CleanupCopy.loss(of: kind)),
                    mark: model.mark(of: kind),
                    toggle: { toggle(nil) }
                )
                .accessibilityIdentifier("cleanup.all")
            }
        }
        VStack(alignment: .leading, spacing: 8) {
            KitLazyCard(
                items: findings.items.enumerated().map { Row(id: $0, item: $1) },
                dividerLeading: checkWidth
            ) { row in
                KitCheckRow(
                    title: Text(verbatim: row.item.name),
                    size: CleanupCopy.size(CleanupSize(item: row.item)),
                    subtitle: Text(verbatim: row.item.place),
                    truncatesNames: true,
                    mark: model.isOn(row.id, in: kind) ? .on : .off,
                    toggle: { toggle(row.id) }
                )
            }
            if findings.didStopEarly {
                KitFooter(text: "This list is not complete.")
            }
            if findings.unlistedCount > 0 {
                KitFooter(text: """
                \(Int(findings.unlistedCount)) more items (\(CleanupCopy.bytes(findings.unlistedBytes))) \
                are not in this list. They stay on the Mac.
                """)
            }
        }
        .disabled(model.phase == .tooOld)
    }

    private func skippedSection(_ entries: [CareSkippedEntry], unlisted: Int) -> some View {
        KitSection(
            header: "Skipped",
            footer: unlisted > 0 ? "\(unlisted) items stay on the Mac." : nil
        ) {
            ForEach(entries, id: \.path) { entry in
                KitRow(
                    verbatimTitle: CleanupItem.name(of: entry.path),
                    verbatimSubtitle: entry.cleanupDetail
                )
                .accessibilityElement(children: .combine)
            }
        }
    }
}

extension CareSkippedEntry {
    var cleanupDetail: String {
        let reason = String(localized: ClientCareCopy.denialReasonLabel(reason))
        return CleanupTool(displayPath: path) == nil ? reason : "\(path)\n\(reason)"
    }
}

extension CleanupItem {
    var name: String {
        label ?? Self.name(of: path)
    }

    var place: String {
        guard label == nil, CleanupTool(displayPath: path) == nil else {
            return path
        }
        return String(path.dropLast(Self.name(of: path).count + 1))
    }

    static func name(of path: String) -> String {
        CleanupTool(displayPath: path)?.name ?? path.split(separator: "/").last.map(String.init) ?? path
    }
}
