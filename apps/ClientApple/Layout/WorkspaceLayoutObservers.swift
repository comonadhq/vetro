import CoreGraphics
import GameController
import SwiftUI

struct WorkspaceMeasuredFrames: Equatable, Sendable {
    var keyboardFrame: CGRect = .zero
    var videoFrame: CGRect = .zero
    var trackpadFrame: CGRect = .zero
    var toolButtonFrame: CGRect = .zero
    var statusBannerFrame: CGRect = .zero
    var compositionFrame: CGRect = .zero
    var speedCardFrame: CGRect = .zero
    var panelFrame: CGRect = .zero
}

struct WorkspaceRegionFramesKey: PreferenceKey {
    static let defaultValue = WorkspaceMeasuredFrames()

    static func reduce(value: inout WorkspaceMeasuredFrames, nextValue: () -> WorkspaceMeasuredFrames) {
        let next = nextValue()
        if !next.keyboardFrame.isEmpty {
            value.keyboardFrame = next.keyboardFrame
        }
        if !next.videoFrame.isEmpty {
            value.videoFrame = next.videoFrame
        }
        if !next.trackpadFrame.isEmpty {
            value.trackpadFrame = next.trackpadFrame
        }
        if !next.toolButtonFrame.isEmpty {
            value.toolButtonFrame = next.toolButtonFrame
        }
        if !next.statusBannerFrame.isEmpty {
            value.statusBannerFrame = next.statusBannerFrame
        }
        if !next.compositionFrame.isEmpty {
            value.compositionFrame = next.compositionFrame
        }
        if !next.speedCardFrame.isEmpty {
            value.speedCardFrame = next.speedCardFrame
        }
        if !next.panelFrame.isEmpty {
            value.panelFrame = next.panelFrame
        }
    }
}

struct HardwareInputObserverModifier: ViewModifier {
    let onChange: @MainActor @Sendable (_ isConnected: Bool, _ hasKeyboard: Bool) -> Void

    private func report() {
        let hasKeyboard = GCKeyboard.coalesced != nil
        onChange(hasKeyboard || !GCMouse.mice().isEmpty, hasKeyboard)
    }

    func body(content: Content) -> some View {
        content
            .onAppear {
                report()
            }
            .onReceive(NotificationCenter.default.publisher(for: .GCKeyboardDidConnect)) { _ in
                report()
            }
            .onReceive(NotificationCenter.default.publisher(for: .GCKeyboardDidDisconnect)) { _ in
                report()
            }
            .onReceive(NotificationCenter.default.publisher(for: .GCMouseDidConnect)) { _ in
                report()
            }
            .onReceive(NotificationCenter.default.publisher(for: .GCMouseDidDisconnect)) { _ in
                report()
            }
    }
}

struct HingeStateObserverModifier: ViewModifier {
    let onChange: @MainActor @Sendable (DeviceHingePosture, Double?) -> Void

    func body(content: Content) -> some View {
        #if compiler(>=6.4)
            if #available(iOS 27.1, *) {
                content.onHingeChange { _, newContext in
                    let posture: DeviceHingePosture
                    let angleDegrees: Double?
                    if let hinge = newContext.hinge {
                        switch hinge.status {
                        case .closed:
                            posture = .closed
                        case .partiallyOpen:
                            posture = .partiallyOpen
                        case .fullyOpen:
                            posture = .fullyOpen
                        default:
                            posture = .unavailable
                        }
                        angleDegrees = hinge.angle.degrees
                    } else {
                        posture = .unavailable
                        angleDegrees = nil
                    }
                    let callback = onChange
                    Task { @MainActor in
                        callback(posture, angleDegrees)
                    }
                }
            } else {
                content
            }
        #else
            content
        #endif
    }
}
