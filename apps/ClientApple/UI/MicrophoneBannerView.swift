import CoreProtocol
import SwiftUI

struct MicrophoneBannerView: View {
    let store: WorkspaceStore

    static func names(in question: MicrophoneQuestion) -> String {
        question.listeners
            .map { $0.name ?? String(localized: "A Mac app") }
            .formatted(.list(type: .and))
    }

    static func words(for question: MicrophoneQuestion) -> LocalizedStringResource {
        "Allow the microphone of this device for \(names(in: question))?"
    }

    var body: some View {
        if let question = store.microphoneQuestion {
            KitBanner {
                KitBannerSymbol(systemImage: "mic.fill", tint: .red)
            } message: {
                VStack(alignment: .leading, spacing: 2) {
                    Text(Self.words(for: question))
                    if store.productivity.devices.microphone.hasProblem {
                        Text("The microphone did not start. Look at Microphone in the Settings app.")
                            .font(.caption)
                    }
                }
            } actions: {
                KitBannerButton(title: "Allow") { store.allowMicrophone(question) }
                KitBannerButton(title: "Don’t Allow", action: store.stopMicrophone)
            }
            .onChange(of: store.isSceneActive && !store.isModalPresented ? question : nil, initial: true) { _, shown in
                store.microphoneQuestionShows(shown)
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
