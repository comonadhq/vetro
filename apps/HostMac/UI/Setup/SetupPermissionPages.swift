import AppKit
import SwiftUI

private let palette = KitPalette.standard

struct SetupMovePage: View {
    let controller: HostSessionController
    let move: HostAppMove
    @State private var isMoving = false
    @State private var hasFailed = false

    var body: some View {
        SetupStage(title: HostSetupPage.move(move).title, text: text) {
            if hasFailed {
                KitErrorText(text: "Vetro could not move itself. Drag it to Applications in the Finder.")
            }
        } quiet: {
            if hasFailed {
                Button("Show in Finder") {
                    NSWorkspace.shared.activateFileViewerSelecting([Bundle.main.bundleURL])
                }
                .buttonStyle(.setupQuiet)
            }
        } primary: {
            Button(title) {
                isMoving = true
                Task {
                    let isLeaving = await controller.sharing.setup.services.move(move)
                    (hasFailed, isMoving) = (!isLeaving, isLeaving)
                }
            }
            .buttonStyle(.kit(.prominent))
            .keyboardShortcut(.defaultAction)
            .disabled(isMoving)
        }
    }

    private var text: String {
        switch move {
        case .copy:
            "Vetro runs from the download now. It needs a fixed place, so that macOS keeps its permissions."
        case .openInstalled:
            "Vetro runs from the download now, and a copy is already in Applications. Use that copy."
        }
    }

    private var title: String {
        switch move {
        case .copy: "Move and Reopen"
        case .openInstalled: "Open the Installed Copy"
        }
    }
}

struct SetupScreenPage: View {
    let controller: HostSessionController
    let access: HostScreenAccess

    var body: some View {
        SetupStage(title: HostSetupPage.showScreen(access).title, text: text) {
            switch access {
            case .notAsked, .allowed:
                SetupPanesDrawing(step: .showScreen)
            case .asked:
                SetupListDrawing(control: .appSwitch)
                SetupNumberedLines(lines: [
                    "In the question of macOS, choose Open System Settings.",
                    "Switch on Vetro for Mac.",
                    "Choose Quit & Reopen. Vetro comes back to this window by itself."
                ])
                SetupWaitingLine(text: "Waiting for macOS")
                HStack(spacing: 6) {
                    Text("Is it on, and this page stays?")
                        .foregroundStyle(palette.textSecondary.color)
                    Button("Restart Vetro") { controller.restartVetro() }
                        .buttonStyle(.setupQuiet)
                }
            case .allowedAfterRestart:
                SetupListDrawing(control: .appSwitch)
            }
        } quiet: {
            if access != .allowedAfterRestart {
                Button("Skip for Now") { controller.skipInSetup(.screenRecording) }
                    .buttonStyle(.setupQuiet)
            }
        } primary: {
            Button(button) { perform() }
                .buttonStyle(.kit(.prominent))
                .keyboardShortcut(.defaultAction)
        }
    }

    private var text: String? {
        switch access {
        case .notAsked, .allowed:
            "macOS asks before an app can see your screen. The picture goes only to phones that you pair, "
                + "and it is encrypted on this Mac."
        case .asked:
            nil
        case .allowedAfterRestart:
            "macOS gives Vetro the screen after a restart of Vetro. This window then comes back by itself."
        }
    }

    private var button: String {
        switch access {
        case .notAsked, .allowed: "Allow Screen Recording"
        case .asked: "Open the List"
        case .allowedAfterRestart: "Restart Vetro"
        }
    }

    private func perform() {
        switch access {
        case .notAsked, .asked, .allowed: controller.openSystemSettings(for: .screenRecording)
        case .allowedAfterRestart: controller.restartVetro()
        }
    }
}

struct SetupControlPage: View {
    let controller: HostSessionController
    let access: HostControlAccess

    private var asksPerApp: Bool {
        controller.accessibilityChecker.asksPerApp
    }

    var body: some View {
        SetupStage(title: title, text: text) {
            switch access {
            case .notAsked, .allowed:
                SetupPanesDrawing(step: .allowControl)
                SetupNotice(
                    title: asksPerApp ? "macOS shows a strong warning next." : "macOS asks you next.",
                    text: "Vetro uses this to click and type for the phones you pair, and for Ask if you turn it on."
                )
            case .asked:
                SetupListDrawing(control: asksPerApp ? .addButton : .appSwitch)
                SetupNumberedLines(lines: lines)
                SetupWaitingLine(text: "Waiting for macOS")
            case .someApps:
                SetupListDrawing(control: .addButton)
            }
        } quiet: {
            Button(access == .someApps ? "Keep Only These Apps" : "Only Watch for Now") {
                controller.skipInSetup(.accessibility)
            }
            .buttonStyle(.setupQuiet)
        } primary: {
            Button([.asked, .someApps].contains(access) ? "Open the List" : "Allow Control") {
                controller.openSystemSettings(for: .accessibility)
            }
            .buttonStyle(.kit(.prominent))
            .keyboardShortcut(.defaultAction)
        }
    }

    private var title: String {
        access == .asked && !asksPerApp ? "Switch on Vetro for Mac" : HostSetupPage.allowControl(access).title
    }

    private var text: String? {
        switch access {
        case .notAsked, .allowed:
            "Vetro needs this to click and type for you. macOS calls it "
                + (asksPerApp ? "System & App Protection Override." : "Accessibility.")
        case .asked:
            nil
        case .someApps:
            AccessibilityGap.someApps.steps
        }
    }

    private var lines: [String] {
        asksPerApp
            ? [
                "Click Add and choose Vetro for Mac under Recently Requested.",
                "Choose Override System Protections.",
                "Read each line. If you agree, allow it and confirm with Touch ID or your password."
            ]
            : [
                "Switch on Vetro for Mac in the list.",
                "Confirm with Touch ID or your password."
            ]
    }
}
