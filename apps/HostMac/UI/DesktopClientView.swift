import AgentHook
import SwiftUI

private let palette = KitPalette.standard

struct DesktopClientView: View {
    let link: DesktopLink
    let setup: DesktopToolSetup
    var home = FileManager.default.homeDirectoryForCurrentUser
    @State var plan: DesktopClientFile.Plan?
    @State private var busy = false
    @State private var result: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            if let plan {
                review(plan)
            } else {
                Menu {
                    ForEach(DesktopClient.allCases, id: \.self) { client in
                        Button(client.rawValue) { preview(client) }
                    }
                } label: {
                    Label("Manage MCP Apps…", systemImage: "link.badge.plus")
                }
                .disabled(busy)
                .accessibilityIdentifier("desktopAsk.manageClients")
                if let result {
                    Text(verbatim: result).font(.callout).foregroundStyle(palette.textSecondary.color)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            if busy { ProgressView().controlSize(.small) }
        }
        .textSelection(.enabled)
    }

    private func review(_ change: DesktopClientFile.Plan) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Label(change.client.rawValue, systemImage: "terminal").font(.headline)
            Text(verbatim: "~/" + change.client.location).font(.callout).foregroundStyle(palette.textSecondary.color)
            Text(verbatim: change.preview)
                .font(.system(.caption, design: .monospaced))
                .fixedSize(horizontal: false, vertical: true)
                .padding(10).frame(maxWidth: .infinity, alignment: .leading)
                .background(palette.badge.color, in: .rect(cornerRadius: KitRadius.inner))
            Text(
                change.adding
                    ? "This adds Vetro for your Mac account. You’ll still choose an app and review each request."
                    : "Remove this entry and disconnect the current tool session. Other settings stay in place."
            )
            .font(.callout).fixedSize(horizontal: false, vertical: true)
            HStack {
                Button("Cancel") { plan = nil }.buttonStyle(.kit())
                Spacer()
                Button(change.adding ? "Add Vetro" : "Remove Vetro") { apply(change) }
                    .buttonStyle(.kit(.consent))
                    .accessibilityIdentifier("desktopAsk.applyClient")
            }.disabled(busy)
        }
    }

    private func preview(_ client: DesktopClient) {
        guard !busy else { return }
        result = nil
        busy = true
        Task {
            defer { busy = false }
            let file = DesktopClientFile(client: client, home: home, helper: setup.path)
            do {
                let change = try await file.preview()
                guard !change.adding || FileManager.default.isExecutableFile(atPath: setup.path) else {
                    result = "Open Vetro from its installed app to finish setup."
                    return
                }
                plan = change
            } catch DesktopClient.Problem.conflict {
                result = "A different Vetro entry is present. Check ~/\(client.location) in your client."
            } catch {
                result = "Can’t safely edit ~/\(client.location). Use the manual setup instead."
            }
        }
    }

    private func apply(_ change: DesktopClientFile.Plan) {
        guard !busy else { return }
        busy = true
        Task {
            defer {
                plan = nil
                busy = false
            }
            do {
                try await change.apply()
                if !change.adding { link.disconnect() }
                let name = change.client.rawValue
                result = change.adding
                    ? "Added to \(name). Start a new client session, then connect to an app from the Ask bar."
                    : "Removed from \(name). Restart the client to reload its settings."
            } catch DesktopClient.Problem.changed {
                result = "The settings changed. Review the entry again."
            } catch {
                result = "Couldn’t save the change. Check access to the settings file."
            }
        }
    }
}
