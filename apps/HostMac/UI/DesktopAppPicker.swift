import AccessibilityReader
import AppKit
import SwiftUI

private let palette = KitPalette.standard

struct DesktopAppPicker: View {
    let mac: HostSessionController
    let choose: (String) -> Void
    @State private var apps: [DesktopAppTarget] = []
    @State private var loading = true
    @State private var error: String?
    @State private var source: FrontApp?

    private var services: HostAskServices { mac.ask.services }

    var body: some View {
        DesktopAppList(
            apps: apps,
            loading: loading,
            error: error,
            current: source?.app.name,
            windows: windows,
            select: select
        )
        .task {
            guard let front = services.desktop.refreshDraft(on: mac) else {
                loading = false
                return
            }
            source = front
            let access = mac.accessibilityChecker
            apps = services.applications.otherApps(from: front).filter { app in
                guard let id = app.bundleID, services.preferences.permits(id) else { return false }
                return access.canControl(.app(bundleID: id))
            }.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
                .map(DesktopAppTarget.running)
            let catalog = await InstalledMacApp.catalog { access.canControl(.app(bundleID: $0)) }
            guard !Task.isCancelled else { return }
            loading = false
            guard services.desktop.availableTarget(on: mac) == front else {
                apps = []
                return
            }
            let allowed = catalog.filter { services.preferences.permits($0.bundleID) }
            apps += services.applications.launchChoices(in: allowed, from: front)
        }
    }

    private func windows() {
        guard let source, services.desktop.refreshDraft(on: mac) == source, services.desktop.phase == .idle,
              !services.assistant.showOnly, !services.desktop.draft.isRecording,
              let draft = DesktopPlan.prepending(DesktopPlan.chooseWindow, to: services.desktop.words) else {
            error = "Check the current app and leave room for one more step."
            return
        }
        choose(draft)
    }

    private func select(_ app: DesktopAppTarget) {
        guard let source, services.desktop.refreshDraft(on: mac) == source, services.desktop.phase == .idle,
              !services.assistant.showOnly, !services.desktop.draft.isRecording, let id = app.identifier,
              services.preferences.permits(id), mac.accessibilityChecker.canControl(.app(bundleID: id)),
              let draft = services.applications.suggestedDraft(for: app, from: source, keeping: services.desktop.words)
        else {
            error = "Check the current app and leave room for one more step."
            return
        }
        choose(draft)
    }
}

struct DesktopAppList: View {
    let apps: [DesktopAppTarget]
    let loading: Bool
    let error: String?
    let current: String?
    let windows: () -> Void
    let select: (DesktopAppTarget) -> Void
    @State private var filter = ""
    @FocusState private var focused: Bool

    private var shown: [DesktopAppTarget] {
        let query = filter.trimmingCharacters(in: .whitespaces)
        return apps.filter { query.isEmpty || $0.name.localizedStandardContains(query) }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Choose an app").kitType(.question)
            Text("Add it to the start of your request. You’ll review the change before it happens.")
                .font(.callout).foregroundStyle(palette.textSecondary.color)
                .fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass").foregroundStyle(palette.textSecondary.color)
                TextField("Search apps on this Mac", text: $filter)
                    .textFieldStyle(.plain).focused($focused)
                    .onSubmit { if shown.count == 1, let only = shown.first { select(only) } }
                if loading {
                    ProgressView().controlSize(.small)
                } else if !filter.isEmpty {
                    Button("Clear search", systemImage: "xmark.circle.fill") { filter = "" }
                        .labelStyle(.iconOnly).buttonStyle(.plain).foregroundStyle(palette.textSecondary.color)
                }
            }
            .padding(8).background(palette.badge.color.opacity(0.7), in: .rect(cornerRadius: KitRadius.inner))
            if let error { Text(error).foregroundStyle(palette.textSecondary.color) }
            if let current, filter.isEmpty {
                Button(action: windows) {
                    HStack {
                        Label("Other windows in \(current)", systemImage: "macwindow.on.rectangle")
                            .lineLimit(1).truncationMode(.middle)
                        Spacer()
                        Image(systemName: "chevron.right").font(.caption)
                    }
                    .padding(9).background(
                        palette.textAction.color.opacity(0.08),
                        in: .rect(cornerRadius: KitRadius.inner)
                    )
                    .foregroundStyle(palette.textAction.color)
                }.buttonStyle(.plain)
            }
            if shown.isEmpty {
                Text(loading ? "Finding apps…" : "No matching apps available.")
                    .foregroundStyle(palette.textSecondary.color).padding(.vertical, 10)
            } else {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 2) {
                        ForEach(shown, id: \.path) { app in
                            Button { select(app) } label: { AppChoice(app: app) }
                                .buttonStyle(.plain)
                                .help(app.path)
                        }
                    }
                }
                .frame(height: min(274, 46 * CGFloat(shown.count)))
            }
        }
        .frame(width: 302)
        .padding(16)
        .onAppear { focused = true }
    }
}

private struct AppChoice: View {
    let app: DesktopAppTarget
    @State private var highlighted = false

    var body: some View {
        HStack(spacing: 9) {
            Image(nsImage: NSWorkspace.shared.icon(forFile: app.path))
                .resizable().frame(width: 30, height: 30).accessibilityHidden(true)
            Text(verbatim: app.name).fontWeight(.medium).lineLimit(1)
            Spacer()
            Text(app.needsLaunch ? "Open" : "Switch").font(.callout)
                .foregroundStyle(highlighted ? palette.textAction.color : palette.textSecondary.color)
            Image(systemName: "plus").foregroundStyle(palette.textSecondary.color)
        }
        .padding(.horizontal, 8)
        .frame(height: 44)
        .background(palette.badge.color.opacity(highlighted ? 0.8 : 0), in: .rect(cornerRadius: KitRadius.inner))
        .contentShape(.rect)
        .onHover { highlighted = $0 }
    }
}
