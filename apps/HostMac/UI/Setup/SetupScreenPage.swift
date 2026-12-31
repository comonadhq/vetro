import SwiftUI

private let palette = KitPalette.standard

extension HostScreenAccess {
    var setupTitle: String {
        switch self {
        case .notChecked, .switchOff(.notAsked): "Show your screen on your phone"
        case .switchOff(.asked): "Switch on Vetro for Mac"
        case .switchOff(.allowedAfterRestart): "Allowed. One restart left"
        case .switchOn, .works: "One last look"
        case .asking: "macOS has a question"
        case .refused: "macOS gave no picture"
        }
    }
}

struct SetupScreenPage: View {
    let controller: HostSessionController
    let access: HostScreenAccess

    var body: some View {
        SetupStage(title: access.setupTitle, text: text) {
            switch access {
            case .notChecked, .switchOff(.notAsked), .switchOn, .asking, .refused, .works:
                SetupMirrorDrawing(isControlled: false)
                progress
            case .switchOff(.asked):
                waitForTheSwitch
            case .switchOff(.allowedAfterRestart):
                SetupListDrawing(control: .appSwitch)
            }
        } quiet: {
            if access != .switchOff(.allowedAfterRestart) {
                Button("Skip for Now") { controller.skipInSetup(.screenRecording) }
                    .buttonStyle(.setupQuiet)
            }
        } primary: {
            Button(button) { controller.openSystemSettings(for: .screenRecording) }
                .buttonStyle(.kit(.prominent))
                .keyboardShortcut(.defaultAction)
                .disabled(controller.sharing.screenCheck == .running)
        }
        .task { await controller.checkScreenIfDue() }
    }

    @ViewBuilder private var progress: some View {
        switch controller.sharing.screenCheck {
        case .idle: EmptyView()
        case .running: SetupWaitingLine(text: access.isAsking ? "Waiting for macOS" : "Vetro looks at the screen…")
        case .failed: KitErrorText(text: "Vetro got no picture. Check the display of this Mac, then try again.")
        }
    }

    @ViewBuilder private var waitForTheSwitch: some View {
        SetupListDrawing(control: .appSwitch)
        SetupNumberedLines(lines: [
            "In the question of macOS, choose Open System Settings.",
            "Switch on Vetro for Mac in Screen & System Audio Recording.",
            "Choose Quit & Reopen. Vetro comes back to this window by itself."
        ])
        SetupWaitingLine(text: "Waiting for macOS")
        Text("Vetro for Mac is not in the list? Click + below the first list, and choose it in Applications.")
            .foregroundStyle(palette.textSecondary.color)
            .fixedSize(horizontal: false, vertical: true)
        HStack(spacing: 6) {
            Text("Is it on, and this page stays?")
                .foregroundStyle(palette.textSecondary.color)
            Button("Restart Vetro") { controller.restartVetro() }
                .buttonStyle(.setupQuiet)
        }
    }

    private var text: String? {
        switch access {
        case .notChecked, .switchOff(.notAsked):
            "macOS asks before an app can see your screen. The picture goes only to phones that you pair, "
                + "and it is encrypted on this Mac."
        case .switchOff(.asked):
            nil
        case .switchOff(.allowedAfterRestart):
            "macOS gives Vetro the screen after a restart of Vetro. This window then comes back by itself."
        case .switchOn, .works:
            "Vetro takes one tiny picture to make sure that your phone gets one, and keeps nothing. "
                + "macOS can ask about it."
        case .asking:
            "This Mac shows a question. If it asks about Vetro and this screen, and you agree, choose Allow there."
        case .refused:
            "macOS asked about the screen and got no Allow. Vetro can ask again when you are ready."
        }
    }

    private var button: String {
        switch access {
        case .notChecked, .switchOff(.notAsked): "Allow Screen Recording"
        case .switchOff(.asked): "Open the List"
        case .switchOff(.allowedAfterRestart): "Restart Vetro"
        case .switchOn, .asking, .works: "Check the Screen"
        case .refused: "Ask Again"
        }
    }
}
