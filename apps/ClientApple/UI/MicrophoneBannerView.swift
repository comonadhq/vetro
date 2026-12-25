import SwiftUI

struct MicrophoneBannerView: View {
    let store: WorkspaceStore

    static func question(for apps: String) -> LocalizedStringResource {
        "Allow the microphone of this device for \(apps)?"
    }

    var body: some View {
        if let apps = store.microphoneQuestion {
            KitBanner {
                KitBannerSymbol(systemImage: "mic.fill", tint: .red)
            } message: {
                VStack(alignment: .leading, spacing: 2) {
                    Text(Self.question(for: apps))
                    if store.productivity.devices.microphone.hasProblem {
                        Text("The microphone did not start. Look at Microphone in the Settings app.")
                            .font(.caption)
                    }
                }
            } actions: {
                KitBannerButton(title: "Allow", action: store.allowMicrophone)
                KitBannerButton(title: "Don’t Allow", action: store.stopMicrophone)
            }
        } else if store.microphonePhase == .on, !store.faceIDLockController.shouldBlockVideoFrames {
            ModeBadge(
                id: "microphone",
                title: "Microphone On",
                systemImage: "mic.fill",
                tint: .red,
                staysOpen: true,
                stopLabel: "Stop the Microphone",
                onStop: store.stopMicrophone
            )
        }
    }
}
