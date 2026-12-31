import SwiftUI

private let palette = KitPalette.standard

enum DesktopMicState: Equatable {
    case off, waiting, open
}

struct DesktopMicButton: View {
    let mac: HostSessionController
    let desktop: DesktopAsk
    @State private var held = false

    private var isHold: Bool { mac.ask.services.preferences.listening == .hold && desktop.takesNewRequest }

    var body: some View {
        let state = desktop.microphone
        Group {
            if isHold {
                DesktopMicFace(state: state)
                    .gesture(DragGesture(minimumDistance: 0).onChanged { _ in
                        guard !held else { return }
                        held = true
                        desktop.holdMicrophone(on: mac)
                    }.onEnded { _ in
                        held = false
                        desktop.releaseMicrophone()
                    })
                    .accessibilityAddTraits(.isButton)
                    .accessibilityAction { press() }
            } else {
                Button(action: press) { DesktopMicFace(state: state) }.buttonStyle(.plain)
            }
        }
        .help(state == .off ? (isHold ? "Hold to talk" : "Talk") : "Turn the microphone off")
        .accessibilityLabel(state == .off ? "Talk" : "Turn the microphone off")
        .accessibilityValue(state == .open ? "Microphone on" : "")
        .accessibilityIdentifier("desktopAsk.dictate")
        .contextMenu {
            DesktopMicrophonePicker(options: mac.ask.services.preferences).pickerStyle(.inline)
            Button("Microphone and Language…") { mac.ask.services.panel.bar.page = .microphone }
        }
    }

    private func press() {
        Task { await desktop.pressMicrophone(on: mac) }
    }
}

struct DesktopMicFace: View {
    let state: DesktopMicState

    var body: some View {
        Image(systemName: state == .off ? "mic" : "mic.fill")
            .font(.system(size: 15, weight: .semibold))
            .foregroundStyle(ink)
            .frame(width: 32, height: 32)
            .background(fill, in: .circle)
            .contentShape(.circle)
    }

    private var ink: Color {
        switch state {
        case .off: palette.textPrimary.color
        case .waiting: palette.textAction.color
        case .open: .white
        }
    }

    private var fill: Color {
        switch state {
        case .off: palette.badge.color
        case .waiting: palette.textAction.color.opacity(0.14)
        case .open: KitTint.red.color
        }
    }
}
