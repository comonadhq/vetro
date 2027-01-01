import AppKit
import SwiftUI
import UniformTypeIdentifiers

struct AskSkippedAppsSheet: View {
    let mac: HostSessionController
    @Bindable var options: DesktopPreferences

    var body: some View {
        AskSheet(title: HostFunction.askSkippedApps.title) {
            ScrollView { VStack(alignment: .leading, spacing: 8) { lists } }
                .frame(maxHeight: min(560, (NSScreen.main?.visibleFrame.height ?? 820) - 220))
                .scrollBounceBehavior(.basedOnSize)
        }
    }

    @ViewBuilder private var lists: some View {
        KitCard {
            KitRow(
                title: "Skip These Apps",
                subtitle: "Ask reads nothing in them. It always skips System Settings, and the terminals and "
                    + "password apps that Vetro knows."
            ) {
                Button("Add App…") { choose($options.blocked) }
                    .buttonStyle(.kit()).accessibilityLabel("Add an App to Skip")
            }
            rows($options.blocked)
        }
        KitCard {
            KitRow(
                title: "Only Point in These Apps",
                subtitle: "Ask finds controls and reads results there. It never presses, from the Mac or a phone."
            ) {
                Button("Add App…") { choose($options.guided) }
                    .buttonStyle(.kit()).accessibilityLabel("Add an App Where Vetro Only Points")
            }
            rows($options.guided)
        }
    }

    private func rows(_ list: Binding<[String: String]>) -> some View {
        ForEach(list.wrappedValue.keys.sorted(), id: \.self) { identifier in
            let name = list.wrappedValue[identifier] ?? identifier
            KitRow(title: name, subtitle: identifier) {
                Button("Remove") { list.wrappedValue[identifier] = nil }
                    .buttonStyle(.kit()).accessibilityLabel("Remove \(name)")
            }
        }
    }

    private func choose(_ list: Binding<[String: String]>) {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.applicationBundle]
        panel.directoryURL = URL(filePath: "/Applications")
        panel.allowsMultipleSelection = false
        guard panel.runModal() == .OK, let url = panel.url, let id = Bundle(url: url)?.bundleIdentifier else {
            return
        }
        mac.interruptAsk(.stopped)
        mac.ask.services.link.disconnect()
        options.guided[id] = nil
        options.blocked[id] = nil
        list.wrappedValue[id] = url.deletingPathExtension().lastPathComponent
    }
}
