import CoreProtocol
import SwiftUI

struct MicrophoneBannerView: View {
    let store: WorkspaceStore

    private static let answer = KitPalette.standard.textAction.color

    private static let problem: LocalizedStringResource =
        "The microphone did not start. Look at Microphone in the Settings app."

    static func spokenWords(for question: MicrophoneQuestion, hasProblem: Bool) -> String {
        ([words(for: question)] + (hasProblem ? [problem] : [])).map { String(localized: $0) }.joined(separator: " ")
    }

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
                        Text(Self.problem)
                            .font(.caption)
                    }
                }
            } actions: {
                KitBannerButton(title: "Don’t Allow", tint: Self.answer, action: store.stopMicrophone)
                KitBannerButton(title: "Allow", tint: Self.answer) { store.allowMicrophone(question) }
            }
            .onChange(of: store.answerableMicrophoneQuestion, initial: true) {
                store.microphoneQuestionShows(store.answerableMicrophoneQuestion)
            }
        }
    }
}
