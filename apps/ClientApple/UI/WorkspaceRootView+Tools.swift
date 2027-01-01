import SwiftUI

extension WorkspaceStore {
    var connectedLine: LocalizedStringResource {
        activeTransportRoute.map { MacWay($0).connectedLine } ?? "Connected"
    }
}

extension WorkspaceRootView {
    func endSession() {
        if let sample = store.sampleReceiver {
            sample.end()
        } else {
            Task { await store.disconnect(reason: "user disconnected") }
        }
    }

    func macLine(of hostName: String) -> String {
        "\(hostName) · \(String(localized: store.connectedLine))"
    }

    var speakChoice: (() -> Void)? {
        guard store.shownKeyboard == nil, !store.screenSetup.hasGamepad else {
            return nil
        }
        return {
            store.runUnlessPalm { Task { await store.toggleDictation() } }
        }
    }

    var gamepadTools: GamepadTools? {
        guard store.screenSetup.hasGamepad else {
            return nil
        }
        return GamepadTools(touchesPicture: store.gamepad.touchesPicture) { tool in
            store.runUnlessPalm {
                withAnimation(Self.layoutAnimation(reduceMotion: reduceMotion)) {
                    store.useGamepadTool(tool)
                }
            }
        }
    }
}
