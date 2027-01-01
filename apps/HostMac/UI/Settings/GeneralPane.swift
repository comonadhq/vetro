import AppKit
import SwiftUI

struct GeneralPane: View {
    let lifecycleStore: HostAppLifecycleStore
    let controller: HostSessionController
    var noticesCatalog: HostThirdPartyNoticeCatalog = (try? HostThirdPartyNoticeCatalog.load()) ?? .empty
    @State private var selectedNoticeID: String?
    @State private var showingNoticesSheet = false

    var body: some View {
        KitPage {
            KitCard {
                KitRow(
                    glyph: KitRowGlyph(systemImage: "arrow.down.circle.fill", tint: .green),
                    title: "Vetro for Mac \(lifecycleStore.versionDisplayString)",
                    subtitle: updateLine
                ) {
                    Button("Check Now") {
                        lifecycleStore.checkForUpdates()
                    }
                    .buttonStyle(.kit())
                    .disabled(!lifecycleStore.canCheckForUpdates)
                }
                .home(.macAppUpdate)
                KitRow(
                    title: HostFunction.updateChannel.title,
                    subtitle: lifecycleStore.includesBetaUpdates
                        ? "Early releases that test new features."
                        : "Releases for everyone."
                ) {
                    Picker(
                        "Update Channel",
                        selection: Binding(
                            get: { lifecycleStore.includesBetaUpdates },
                            set: { lifecycleStore.setIncludesBetaUpdates($0) }
                        )
                    ) {
                        Text("Stable").tag(false)
                        Text("Beta").tag(true)
                    }
                    .labelsHidden()
                    .pickerStyle(.menu)
                    .fixedSize()
                    .disabled(!lifecycleStore.updateAvailability.isReady)
                }
                .home(.updateChannel)
            }
            KitSectionHeader(title: "Launch")
            KitCard {
                KitRow(title: HostFunction.startWithMac.title, subtitle: HostFunction.startWithMac.sentence) {
                    Toggle(
                        HostFunction.startWithMac.title,
                        isOn: Binding(
                            get: { lifecycleStore.isLaunchAtStartupEnabled },
                            set: { lifecycleStore.setLaunchAtStartup($0) }
                        )
                    )
                    .toggleStyle(.switch)
                    .labelsHidden()
                }
                .home(.startWithMac)
                if lifecycleStore.needsStartupApprovalGuidance {
                    approvalRow
                }
                if let errorMessage = lifecycleStore.lastLifecycleError {
                    KitRow(
                        glyph: KitRowGlyph(systemImage: "exclamationmark.triangle.fill", tint: .red),
                        title: errorMessage
                    )
                }
            }
            KitSectionHeader(title: "Sessions")
            if controller.offersBlackScreens {
                BlackScreensSection(controller: controller)
            }
            SessionEndSection(controller: controller)
            KitSectionHeader(title: HostFunction.licenses.title)
            KitCard {
                ForEach(noticesCatalog.primaryEntries) { entry in
                    KitRow(title: entry.name, subtitle: "\(entry.license) · \(entry.notice)") {
                        Button("View") {
                            selectedNoticeID = entry.id
                            showingNoticesSheet = true
                        }
                        .buttonStyle(.kit())
                    }
                }
                KitRow(title: "Third-Party Licenses", subtitle: thirdPartySummary) {
                    Button("View Licenses") {
                        selectedNoticeID = noticesCatalog.thirdPartyEntries.first?.id
                        showingNoticesSheet = true
                    }
                    .buttonStyle(.kit())
                    .disabled(noticesCatalog.entries.isEmpty)
                }
                KitRow(title: "Privacy Policy", subtitle: "How Vetro handles personal data.") {
                    Button("Open") {
                        openLegalPage("https://vetro.comonad.co.uk/privacy")
                    }
                    .buttonStyle(.kit())
                    .accessibilityLabel("Open Privacy Policy")
                }
                KitRow(title: "Terms of Use", subtitle: "The terms for the Vetro apps we distribute.") {
                    Button("Open") {
                        openLegalPage("https://vetro.comonad.co.uk/terms")
                    }
                    .buttonStyle(.kit())
                    .accessibilityLabel("Open Terms of Use")
                }
            }
            .home(.licenses)
        }
        .onAppear {
            lifecycleStore.refreshLaunchAtStartupStatus()
        }
        .sheet(isPresented: $showingNoticesSheet) {
            HostThirdPartyNoticesSheet(catalog: noticesCatalog, initialSelectionID: selectedNoticeID)
                .presentationPreventsAppTermination(false)
        }
    }

    private func openLegalPage(_ address: String) {
        guard let url = URL(string: address) else {
            return
        }
        NSWorkspace.shared.open(url)
    }

    private var thirdPartySummary: String {
        guard !noticesCatalog.thirdPartyEntries.isEmpty else {
            return "Bundled third-party notices are unavailable in this build."
        }
        let goCount = noticesCatalog.linkedGoModuleCount
        return "The code of \(goCount) Go modules, the Go runtime, Sparkle and Cloudflare."
    }

    private var updateLine: String {
        switch lifecycleStore.updateAvailability {
        case .ready:
            "Vetro for Mac looks for updates on its own."
        case .unconfigured:
            "This copy of Vetro can’t update itself. Get the new version from the place where you got this one."
        case .disabledForTests:
            "Updates are off in this build."
        }
    }

    private var approvalRow: some View {
        KitRow(
            glyph: KitRowGlyph(systemImage: "exclamationmark.triangle.fill", tint: .caution),
            title: "Approve Vetro for Mac in System Settings > Login Items."
        ) {
            HStack(spacing: 8) {
                Button("Open Login Items") {
                    if let url = URL(string: "x-apple.systempreferences:com.apple.LoginItems-Settings.extension") {
                        NSWorkspace.shared.open(url)
                    }
                }
                .buttonStyle(.kit())
                Button("Recheck") {
                    lifecycleStore.refreshLaunchAtStartupStatus()
                }
                .buttonStyle(.kit())
            }
        }
    }
}
