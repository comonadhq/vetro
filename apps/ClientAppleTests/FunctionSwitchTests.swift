import SwiftUI
import Testing
import UIKit
@testable import VetroClient

@Suite("The Switch of a Function", .serialized, .timeLimit(.minutes(1)))
@MainActor
struct FunctionSwitchTests {
    @Test("A switch that is on goes off also when the function cannot work [control:switch-off-works]", arguments: [
        (true, true), (false, false)
    ])
    func offAlwaysWorks(isOn: Bool, isEnabled: Bool) async throws {
        try await TestWindowLease.withWindow(frame: CGRect(x: 0, y: 0, width: 390, height: 200)) { window in
            window.rootViewController = UIHostingController(rootView: FunctionSwitch(
                .simulatorFingers,
                block: .needsNewerXcode,
                isOn: .constant(isOn)
            ))
            window.makeKeyAndVisible()
            try await waitForClientCondition(label: "the switch") {
                window.layoutIfNeeded()
                return control(in: window)?.isEnabled == isEnabled
            }
        }
    }

    private func control(in view: UIView) -> UISwitch? {
        view as? UISwitch ?? view.subviews.lazy.compactMap(control).first
    }
}
