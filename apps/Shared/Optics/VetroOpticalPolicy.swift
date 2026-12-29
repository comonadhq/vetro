import SwiftUI

struct VetroOpticalPolicy: Equatable, Sendable {
    enum Motion: Sendable { case full, reduced, still }

    let suspended: Bool
    let motion: Motion
    let glass: Bool
    let meterInterval: Duration?
    var reflectsTilt: Bool { glass && motion == .full }

    init(
        active: Bool = true,
        reduceMotion: Bool = false,
        reduceTransparency: Bool = false,
        increasedContrast: Bool = false,
        thermal: ProcessInfo.ThermalState = .nominal,
        lowPower: Bool = false
    ) {
        suspended = !active || thermal == .serious || thermal == .critical
        let limited = lowPower || thermal == .fair
        motion = suspended || reduceMotion ? .still : limited ? .reduced : .full
        glass = !reduceTransparency && !increasedContrast && !lowPower && thermal == .nominal
        meterInterval = suspended ? nil : .milliseconds(motion == .full ? 80 : 250)
    }
}

extension EnvironmentValues {
    @Entry var vetroOptics = VetroOpticalPolicy()
}

struct VetroOptics: ViewModifier {
    var visible: Bool?
    @Environment(\.scenePhase) private var phase
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorSchemeContrast) private var contrast
    @State private var thermal = ProcessInfo.processInfo.thermalState
    @State private var lowPower = ProcessInfo.processInfo.isLowPowerModeEnabled

    func body(content: Content) -> some View {
        let policy = VetroOpticalPolicy(
            active: visible ?? (phase == .active),
            reduceMotion: reduceMotion,
            reduceTransparency: reduceTransparency,
            increasedContrast: contrast == .increased,
            thermal: thermal,
            lowPower: lowPower
        )
        content
            .environment(\.vetroOptics, policy)
            .onReceive(NotificationCenter.default.publisher(for: ProcessInfo.thermalStateDidChangeNotification)) { _ in
                thermal = ProcessInfo.processInfo.thermalState
            }
            .onReceive(NotificationCenter.default.publisher(for: .NSProcessInfoPowerStateDidChange)) { _ in
                lowPower = ProcessInfo.processInfo.isLowPowerModeEnabled
            }
    }
}
