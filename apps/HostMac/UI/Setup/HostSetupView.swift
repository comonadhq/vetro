import AppKit
import SwiftUI

private let palette = KitPalette.standard

struct HostSetupView: View {
    static let size = CGSize(width: 780, height: 560)
    static let restTime: Duration = .milliseconds(800)

    let controller: HostSessionController
    let lifecycleStore: HostAppLifecycleStore
    @State private var shownPage: HostSetupPage?
    @State private var justDone: HostSetupStep?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityVoiceOverEnabled) private var hasVoiceOver

    init(controller: HostSessionController, lifecycleStore: HostAppLifecycleStore) {
        (self.controller, self.lifecycleStore) = (controller, lifecycleStore)
        _shownPage = State(initialValue: hostSetupPage(for: controller.setupFacts))
    }

    var body: some View {
        let facts = controller.setupFacts
        let page = hostSetupPage(for: facts)
        HStack(spacing: 0) {
            VStack(alignment: .leading) {
                SetupRail(facts: facts, pairedPhone: controller.newestPhoneName)
                Spacer()
                if controller.isHosting, controller.sharing.wish == .notSet {
                    KitCard { ViewOnlyRow(controller: controller) }
                }
            }
            .padding(.top, 48)
            .padding(.horizontal, 18)
            .frame(width: 236)
            .frame(maxHeight: .infinity)
            .background(palette.card.color)
            Rectangle()
                .fill(palette.divider.color)
                .frame(width: 1)
                .accessibilityHidden(true)
            ZStack {
                if let justDone {
                    SetupStepDone(step: justDone, continuesByItself: !hasVoiceOver) { move(to: page) }
                        .transition(.opacity)
                } else if let shownPage {
                    stage(shownPage)
                        .id(shownPage)
                        .transition(pageTransition)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .clipped()
        }
        .frame(width: Self.size.width, height: Self.size.height)
        .background(palette.canvas.color)
        .tint(KitTint.blue.color)
        .onChange(of: page) { old, new in follow(from: old, to: new) }
        .task(id: justDone) {
            guard justDone != nil, !hasVoiceOver else {
                return
            }
            try? await Task.sleep(for: Self.restTime)
            if !Task.isCancelled {
                move(to: hostSetupPage(for: controller.setupFacts))
            }
        }
        .task {
            while !Task.isCancelled {
                await controller.lookAtPermissions(alsoInANewStart: true)
                try? await Task.sleep(for: .seconds(1))
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            lifecycleStore.refreshLaunchAtStartupStatus()
            Task { await controller.askAgainForTheLocalNetwork() }
        }
    }

    private var pageTransition: AnyTransition {
        reduceMotion
            ? .opacity
            : .asymmetric(insertion: .offset(x: 24).combined(with: .opacity), removal: .opacity)
    }

    private func follow(from old: HostSetupPage?, to new: HostSetupPage?) {
        let doneStep = old?.step.flatMap { step in
            step != .scan && hostSetupStepState(step, for: controller.setupFacts) == .done ? step : nil
        }
        guard let doneStep else {
            move(to: new)
            return
        }
        withAnimation(.easeOut(duration: 0.35)) { justDone = doneStep }
        NSApplication.shared.requestUserAttention(.informationalRequest)
    }

    private func move(to page: HostSetupPage?) {
        withAnimation(.easeOut(duration: 0.28)) {
            justDone = nil
            shownPage = page
        }
        if let page {
            AccessibilityNotification.Announcement(page.spokenPlace).post()
        }
    }

    @ViewBuilder private func stage(_ page: HostSetupPage) -> some View {
        switch page {
        case let .move(move): SetupMovePage(controller: controller, move: move)
        case let .showScreen(access): SetupScreenPage(controller: controller, access: access)
        case let .allowControl(access): SetupControlPage(controller: controller, access: access)
        case .readingDevices: ProgressView()
        case .explainCode: SetupExplainCodePage(controller: controller)
        case .scan: SetupScanPage(controller: controller)
        case .tryIt: SetupTryItPage(controller: controller)
        case .homeAndAway: SetupWaysPage(controller: controller, lifecycleStore: lifecycleStore)
        }
    }
}

private struct SetupStepDone: View {
    let step: HostSetupStep
    let continuesByItself: Bool
    let goOn: () -> Void

    var body: some View {
        VStack(spacing: 14) {
            Image(systemName: "checkmark.circle.fill")
                .font(.system(size: 54))
                .foregroundStyle(KitTint.green.color)
                .accessibilityHidden(true)
            Text(step.doneLine)
                .font(.title2.weight(.semibold))
                .foregroundStyle(palette.textPrimary.color)
            if !continuesByItself {
                Button("Continue", action: goOn)
                    .buttonStyle(.kit(.prominent))
                    .keyboardShortcut(.defaultAction)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

extension HostSetupStep {
    var doneLine: String {
        switch self {
        case .showScreen: "Your screen is ready"
        case .allowControl: "Your phone can control this Mac"
        case .scan: "Your phone is paired"
        }
    }
}

extension HostSetupPage {
    var title: String {
        switch self {
        case .move: "Move Vetro to Applications"
        case .showScreen(.asked): "Switch on Vetro for Mac"
        case .showScreen(.allowedAfterRestart): "Allowed. One restart left"
        case .showScreen(.notAsked), .showScreen(.allowed): "Show your screen on your phone"
        case .allowControl(.asked): "Add Vetro for Mac"
        case .allowControl(.someApps): "Vetro can control only some apps"
        case .allowControl(.notAsked), .allowControl(.allowed): "Let your phone control this Mac"
        case .readingDevices: "Set Up Vetro"
        case .explainCode: "Let your phone find this Mac"
        case .scan: "Scan the code"
        case .tryIt: "Try it from your phone"
        case .homeAndAway: "At home and away"
        }
    }

    var spokenPlace: String {
        guard let step else {
            return title
        }
        return "Step \(step.rawValue) of \(HostSetupStep.allCases.count). \(title)"
    }
}
