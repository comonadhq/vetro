import AgentHook
import SwiftUI

private let palette = KitPalette.standard

struct DesktopClientView: View {
    let client: DesktopClient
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
                Button("Add or Remove for Me…") { preview() }
                    .buttonStyle(.kit())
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
            Text(verbatim: "~/" + change.location).font(.callout).foregroundStyle(palette.textSecondary.color)
            Text(verbatim: change.preview)
                .font(.system(.caption, design: .monospaced))
                .fixedSize(horizontal: false, vertical: true)
                .padding(10).frame(maxWidth: .infinity, alignment: .leading)
                .background(palette.badge.color, in: .rect(cornerRadius: KitRadius.inner))
            Text(
                change.adding
                    ? "This adds Vetro for your Mac account. You still choose an app and review each request."
                    : "This removes the entry and disconnects the assistant. Other settings stay in place."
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

    private func preview() {
        guard !busy, let file = DesktopClientFile(client: client, home: home, helper: setup.path) else { return }
        result = nil
        busy = true
        Task {
            defer { busy = false }
            do {
                let change = try await file.preview()
                guard !change.adding || FileManager.default.isExecutableFile(atPath: setup.path) else {
                    result = "Open Vetro from its installed app to finish setup."
                    return
                }
                plan = change
            } catch DesktopClient.Problem.conflict {
                result = "\(client.rawValue) has another entry with the name vetro. Check ~/\(file.location)."
            } catch {
                let entry = client.entry(helper: setup.path) ?? ""
                result = "Vetro can’t safely edit ~/\(file.location), so it changed nothing. To add Vetro yourself, "
                    + "put this entry below “\(client.group)”:\n\(entry)"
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
                    ? "Added to \(name). Start a new session there."
                    : "Removed from \(name). Start a new session there."
            } catch DesktopClient.Problem.changed {
                result = "The settings changed. Review the entry again."
            } catch {
                result = "Couldn’t save the change. Check access to the settings file."
            }
        }
    }
}
