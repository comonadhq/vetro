import SwiftUI

private let palette = KitPalette.standard

struct HostThirdPartyNoticesSheet: View {
    let catalog: HostThirdPartyNoticeCatalog
    @Environment(\.dismiss) private var dismiss
    @State private var query = ""
    @State private var selectedID: String?

    init(catalog: HostThirdPartyNoticeCatalog, initialSelectionID: String? = nil) {
        self.catalog = catalog
        _selectedID = State(initialValue: initialSelectionID ?? catalog.entries.first?.id)
    }

    private var filteredEntries: [HostThirdPartyNoticeEntry] {
        catalog.filteredEntries(matching: query)
    }

    private var selectedEntry: HostThirdPartyNoticeEntry? {
        if let selectedID, let match = filteredEntries.first(where: { $0.id == selectedID }) {
            return match
        }
        return filteredEntries.first
    }

    private var groupedSections: [(category: HostThirdPartyNoticeCategory, entries: [HostThirdPartyNoticeEntry])] {
        let order: [HostThirdPartyNoticeCategory] = [
            .app,
            .specification,
            .method,
            .goRuntime,
            .swiftPackage,
            .optionalTool,
            .optionalModel,
            .goModule
        ]
        return order.compactMap { category in
            let items = filteredEntries.filter { $0.category == category }
            return items.isEmpty ? nil : (category: category, entries: items)
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            headerBar
            Divider()
            HStack(spacing: 0) {
                sidebar
                Divider()
                detailPane
            }
        }
        .frame(minWidth: 780, minHeight: 540)
        .background(palette.canvas.color)
    }

    private var headerBar: some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text("Open-Source Licenses")
                    .font(.headline)
                    .foregroundStyle(palette.textPrimary.color)
                Text("\(catalog.entries.count) bundled notices for Vetro for Mac")
                    .font(.subheadline)
                    .foregroundStyle(palette.textSecondary.color)
            }
            Spacer()
            Button("Done") {
                dismiss()
            }
            .buttonStyle(.kit(.prominent))
            .keyboardShortcut(.cancelAction)
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 12)
        .background(palette.card.color)
    }

    private var sidebar: some View {
        VStack(spacing: 8) {
            KitSearchField(prompt: "Filter Licenses", text: $query)
                .padding(.horizontal, 12)
                .padding(.top, 12)
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 12) {
                    if groupedSections.isEmpty {
                        Text(emptySearchMessage)
                            .font(.callout)
                            .foregroundStyle(palette.textSecondary.color)
                            .padding(.horizontal, 8)
                            .padding(.top, 8)
                    } else {
                        ForEach(groupedSections, id: \.category) { section in
                            sectionView(category: section.category, entries: section.entries)
                        }
                    }
                }
                .padding(.horizontal, 12)
                .padding(.bottom, 12)
            }
        }
        .frame(width: 260)
        .background(palette.canvas.color)
    }

    private var emptySearchMessage: String {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        return "No Results for “\(trimmed)”"
    }

    private func sectionView(
        category: HostThirdPartyNoticeCategory,
        entries: [HostThirdPartyNoticeEntry]
    ) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            let heading = category == .goModule
                ? "\(category.sectionTitle) (\(entries.count))"
                : category.sectionTitle
            Text(heading)
                .font(.caption.weight(.semibold))
                .foregroundStyle(palette.textSecondary.color)
                .padding(.horizontal, 8)
                .accessibilityAddTraits(.isHeader)
            ForEach(entries) { entry in
                sidebarRow(entry, isSelected: entry.id == selectedEntry?.id)
            }
        }
    }

    private func sidebarRow(_ entry: HostThirdPartyNoticeEntry, isSelected: Bool) -> some View {
        Button {
            selectedID = entry.id
        } label: {
            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: entry.name)
                    .font(.body)
                    .foregroundStyle(palette.textPrimary.color)
                    .lineLimit(1)
                Text(verbatim: "\(entry.version) · \(entry.license)")
                    .font(.caption)
                    .foregroundStyle(palette.textSecondary.color)
                    .lineLimit(1)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 8)
            .padding(.vertical, 6)
            .background(
                isSelected ? palette.card.color : .clear,
                in: .rect(cornerRadius: KitRadius.inner, style: .continuous)
            )
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    @ViewBuilder private var detailPane: some View {
        if let entry = selectedEntry {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(verbatim: entry.name)
                            .font(.title3.weight(.semibold))
                            .foregroundStyle(palette.textPrimary.color)
                        Text(verbatim: "\(entry.version) · \(entry.license)")
                            .font(.subheadline)
                            .foregroundStyle(palette.textSecondary.color)
                        if let sourceModule = entry.sourceModule, sourceModule != "std" {
                            Text(verbatim: sourceModule)
                                .font(.caption.monospaced())
                                .foregroundStyle(palette.textSecondary.color)
                                .textSelection(.enabled)
                        }
                        if !entry.notice.isEmpty, entry.notice != entry.sourceModule {
                            Text(verbatim: entry.notice)
                                .font(.callout)
                                .foregroundStyle(palette.textSecondary.color)
                                .fixedSize(horizontal: false, vertical: true)
                                .padding(.top, 2)
                        }
                    }
                    Divider()
                    Text(verbatim: entry.licenseText)
                        .font(.footnote.monospaced())
                        .foregroundStyle(palette.textPrimary.color)
                        .textSelection(.enabled)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .padding(20)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(palette.card.color)
        } else {
            VStack {
                Text("Select a license to read its notice text.")
                    .foregroundStyle(palette.textSecondary.color)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(palette.card.color)
        }
    }
}
