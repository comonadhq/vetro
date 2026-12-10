import SwiftUI

private let palette = KitPalette.standard

struct ThirdPartyNoticesView: View {
    let entries: [ThirdPartyNoticeEntry]
    @State private var query = ""
    @State private var selectedEntry: ThirdPartyNoticeEntry?

    private var filteredEntries: [ThirdPartyNoticeEntry] {
        let needle = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !needle.isEmpty else {
            return entries
        }
        return entries.filter { entry in
            let fields = [entry.name, entry.version, entry.license, entry.notice]
                + (entry.sourceModule.map { [$0] } ?? [])
            return fields.contains { $0.localizedStandardContains(needle) }
        }
    }

    private var runtimeEntries: [ThirdPartyNoticeEntry] {
        filteredEntries.filter { $0.category == .goRuntime }
    }

    private var goModuleEntries: [ThirdPartyNoticeEntry] {
        filteredEntries.filter { $0.category == .goModule }
    }

    private var swiftPackageEntries: [ThirdPartyNoticeEntry] {
        filteredEntries.filter { $0.category == .swiftPackage }
    }

    var body: some View {
        VStack(spacing: 0) {
            KitScrollPage {
                if filteredEntries.isEmpty {
                    KitCard {
                        Text(SettingsIndex.emptyMessage(for: query))
                            .font(.body)
                            .foregroundStyle(palette.textSecondary.color)
                            .frame(maxWidth: .infinity)
                            .padding(.horizontal, KitMetrics.rowInset)
                            .padding(.vertical, 24)
                    }
                } else {
                    if !runtimeEntries.isEmpty {
                        noticeSection(header: "Runtime", items: runtimeEntries)
                    }
                    if !goModuleEntries.isEmpty {
                        noticeSection(header: "Linked Libraries (\(goModuleEntries.count))", items: goModuleEntries)
                    }
                    if !swiftPackageEntries.isEmpty {
                        noticeSection(header: "Swift Packages", items: swiftPackageEntries)
                    }
                }
            }
            bottomSearchBar
        }
        .sheet(item: $selectedEntry) { entry in
            ThirdPartyNoticeDetailSheet(entry: entry, onClose: { selectedEntry = nil })
        }
    }

    private func noticeSection(header: LocalizedStringResource, items: [ThirdPartyNoticeEntry]) -> some View {
        KitSection(header: header) {
            ForEach(items) { entry in
                Button {
                    selectedEntry = entry
                } label: {
                    noticeRow(entry)
                }
                .buttonStyle(.plain)
                .containerValue(\.kitDividerLeading, KitMetrics.rowInset)
            }
        }
    }

    private func noticeRow(_ entry: ThirdPartyNoticeEntry) -> some View {
        HStack(spacing: KitMetrics.tileGap) {
            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: entry.name)
                    .font(.body)
                    .foregroundStyle(palette.textPrimary.color)
                Text(verbatim: "\(entry.version) · \(entry.license)")
                    .font(.subheadline)
                    .foregroundStyle(palette.textSecondary.color)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            Image(systemName: "chevron.forward")
                .font(.footnote.weight(.semibold))
                .foregroundStyle(palette.textSecondary.color)
                .accessibilityHidden(true)
        }
        .padding(.horizontal, KitMetrics.rowInset)
        .padding(.vertical, 10)
        .frame(maxWidth: .infinity, minHeight: 52, alignment: .leading)
        .contentShape(.rect)
    }

    private var bottomSearchBar: some View {
        HStack(spacing: 10) {
            Image(systemName: "magnifyingglass")
                .font(.body.weight(.medium))
                .foregroundStyle(palette.textSecondary.color)
                .accessibilityHidden(true)
            TextField("Filter Licenses", text: $query)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .foregroundStyle(palette.textPrimary.color)
                .accessibilityIdentifier("notices.searchField")
            if !query.isEmpty {
                Button {
                    query = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundStyle(palette.textSecondary.color)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Clear filter")
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 11)
        .background(palette.card.color, in: .capsule)
        .frame(maxWidth: KitMetrics.sheetWidth)
        .padding(.horizontal, KitMetrics.rowInset)
        .padding(.top, 8)
        .padding(.bottom, 12)
        .frame(maxWidth: .infinity)
        .background(palette.canvas.color)
    }
}

struct ThirdPartyNoticeDetailSheet: View {
    let entry: ThirdPartyNoticeEntry
    let onClose: () -> Void

    var body: some View {
        KitSheet(
            verbatimTitle: entry.name,
            verbatimSubtitle: "\(entry.version) · \(entry.license)",
            onClose: onClose,
            content: {
                KitScrollPage {
                    if let sourceModule = entry.sourceModule, sourceModule != "std" {
                        KitSection(header: "Library") {
                            KitValueRow(title: "Module", verbatimValue: sourceModule)
                            KitValueRow(title: "Version", verbatimValue: entry.version)
                            KitValueRow(title: "License", verbatimValue: entry.license)
                        }
                    }
                    KitSection(header: "License Text") {
                        Text(verbatim: entry.licenseText)
                            .font(.footnote)
                            .foregroundStyle(palette.textPrimary.color)
                            .textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(KitMetrics.rowInset)
                    }
                }
            }
        )
    }
}
