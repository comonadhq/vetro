import SwiftUI

private let palette = KitPalette.standard

struct SetupExplainCodePage: View {
    let controller: HostSessionController

    var body: some View {
        SetupStage(
            title: HostSetupPage.explainCode.title,
            text: "macOS can ask about your local network now. Choose Allow, so your phone can find this Mac on your "
                + "Wi-Fi."
        ) {
            WayDiagram(way: .wifi, state: .looking)
                .frame(maxWidth: .infinity)
                .accessibilityHidden(true)
            SetupSkippedLines(controller: controller)
        } quiet: {
            EmptyView()
        } primary: {
            Button("Show the Code") {
                Task { await controller.showCodeInSetup() }
            }
            .buttonStyle(.kit(.prominent))
            .keyboardShortcut(.defaultAction)
        }
    }
}

struct SetupScanPage: View {
    static let networkQuestion = "macOS asks about your local network. Choose Allow, so your phone can find this Mac."
    static let questionTime: Duration = .seconds(8)

    let controller: HostSessionController
    @State private var request = PairingCodeRequest()
    @State private var hasWaitedForTheAnswer = false
    @State private var isAskingToStartAgain = false

    var body: some View {
        SetupStage(title: HostSetupPage.scan.title) {
            SetupSkippedLines(controller: controller)
            if !controller.shownDevices.isReadable {
                KitErrorText(text: controller.emptyDevicesLine)
                if controller.shownDevices == .keyMissing {
                    Button(HostConnectStep.startAgain.title) { isAskingToStartAgain = true }
                        .buttonStyle(.kit())
                }
            } else if !controller.isHosting, let reason = controller.errorMessage(in: .hosting) {
                KitErrorText(text: reason)
            } else {
                PairingCodeColumns(controller: controller, request: $request, networkQuestion: question)
            }
        } quiet: {
            EmptyView()
        } primary: {
            EmptyView()
        }
        .keepsPairingCode(of: controller, request: $request)
        .asksToStartAgain(controller, isPresented: $isAskingToStartAgain)
        .onDisappear {
            Task { await controller.endSharingSetupWork(.pairing) }
        }
        .task {
            try? await Task.sleep(for: Self.questionTime)
            hasWaitedForTheAnswer = !Task.isCancelled
        }
    }

    private var question: String? {
        let isOpen = controller.enableBonjour && [.unknown, .waiting].contains(controller.sharing.localNetwork)
        return isOpen && !hasWaitedForTheAnswer ? Self.networkQuestion : nil
    }
}

struct SetupSkippedLines: View {
    let controller: HostSessionController

    var body: some View {
        let facts = controller.setupFacts
        if facts.screen.proof == nil {
            let isOn = facts.screen.permission == .allowed
            SetupCautionLine(
                text: isOn
                    ? "Vetro did not see a picture of this screen yet."
                    : "Your phone will connect but show no picture.",
                action: isOn ? "Check It Now" : "Allow It Now"
            ) {
                controller.returnInSetup(to: .screenRecording)
            }
        }
        if facts.control != .allowed {
            SetupCautionLine(
                text: facts.control == .someApps
                    ? "Your phone can control only some apps."
                    : "Your phone can only watch.",
                action: "Allow It Now"
            ) {
                controller.returnInSetup(to: .accessibility)
            }
        }
    }
}

struct SetupTryItPage: View {
    let controller: HostSessionController

    var body: some View {
        SetupStage(
            title: HostSetupPage.tryIt.title,
            text: "Your Mac is on your phone now. Vetro does not keep this text."
        ) {
            PairingPracticeField()
        } quiet: {
            EmptyView()
        } primary: {
            Button("Next") { controller.sharing.setup.hasPracticed = true }
                .buttonStyle(.kit(.prominent))
        }
    }
}

struct PairingPracticeField: View {
    static let firstLine = "Hello from your phone."
    static let text = ([
        firstLine,
        "Tap here and type your name.",
        "",
        "Scroll down with two fingers.",
        "Drag over this line to select it.",
        ""
    ] + (1 ... 24).map { "Line \($0). Scroll on." } + ["", "This is the end. Now scroll up again."])
        .joined(separator: "\n")

    @State private var text = Self.text
    @FocusState private var isFocused: Bool

    var body: some View {
        TextEditor(text: $text)
            .font(.title2)
            .foregroundStyle(palette.textPrimary.color)
            .scrollContentBackground(.hidden)
            .padding(10)
            .frame(height: 230)
            .background(palette.card.color, in: .rect(cornerRadius: KitRadius.outer, style: .continuous))
            .focused($isFocused)
            .accessibilityLabel("Practice Field")
            .accessibilityIdentifier("host.practiceField")
            .onAppear { isFocused = true }
    }
}
