import CoreGraphics
import GameController
import SwiftUI

struct WorkspaceMeasuredFrames: Equatable, Sendable {
    var utilityStripFrame: CGRect = .zero
    var videoFrame: CGRect = .zero
    var controlsFrame: CGRect = .zero
    var floatingBarFrame: CGRect = .zero
    var fullScreenStatusPillFrame: CGRect = .zero
    var statusBannerFrame: CGRect = .zero
}

struct WorkspaceRegionFramesKey: PreferenceKey {
    static let defaultValue = WorkspaceMeasuredFrames()

    static func reduce(value: inout WorkspaceMeasuredFrames, nextValue: () -> WorkspaceMeasuredFrames) {
        let next = nextValue()
        if !next.utilityStripFrame.isEmpty {
            value.utilityStripFrame = next.utilityStripFrame
        }
        if !next.videoFrame.isEmpty {
            value.videoFrame = next.videoFrame
        }
        if !next.controlsFrame.isEmpty {
            value.controlsFrame = next.controlsFrame
        }
        if !next.floatingBarFrame.isEmpty {
            value.floatingBarFrame = next.floatingBarFrame
        }
        if !next.fullScreenStatusPillFrame.isEmpty {
            value.fullScreenStatusPillFrame = next.fullScreenStatusPillFrame
        }
        if !next.statusBannerFrame.isEmpty {
            value.statusBannerFrame = next.statusBannerFrame
        }
    }
}

struct HardwareInputObserverModifier: ViewModifier {
    let onChange: @MainActor @Sendable (Bool) -> Void

    private static var hasConnectedHardwareInput: Bool {
        GCKeyboard.coalesced != nil || !GCMouse.mice().isEmpty
    }

    func body(content: Content) -> some View {
        content
            .onAppear {
                onChange(Self.hasConnectedHardwareInput)
            }
            .onReceive(NotificationCenter.default.publisher(for: .GCKeyboardDidConnect)) { _ in
                onChange(Self.hasConnectedHardwareInput)
            }
            .onReceive(NotificationCenter.default.publisher(for: .GCKeyboardDidDisconnect)) { _ in
                onChange(Self.hasConnectedHardwareInput)
            }
            .onReceive(NotificationCenter.default.publisher(for: .GCMouseDidConnect)) { _ in
                onChange(Self.hasConnectedHardwareInput)
            }
            .onReceive(NotificationCenter.default.publisher(for: .GCMouseDidDisconnect)) { _ in
                onChange(Self.hasConnectedHardwareInput)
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
