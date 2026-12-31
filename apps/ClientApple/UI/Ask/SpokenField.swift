import SwiftUI
import UIKit

private let palette = KitPalette.standard

struct SpokenField: View {
    @Bindable var draft: AskDraft
    let prompt: LocalizedStringResource
    let spokenPrompt: LocalizedStringResource
    let identifier: String
    let canListen: Bool
    var isEditing: FocusState<Bool>.Binding
    let touch: (MicrophoneTouch) -> Void

    @Environment(\.dynamicTypeSize) private var textSize

    var body: some View {
        let layout = textSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .trailing, spacing: 4))
            : AnyLayout(HStackLayout(alignment: .bottom, spacing: 4))
        layout {
            Group {
                if draft.isRecording {
                    words
                } else {
                    TextField(prompt, text: $draft.text, axis: .vertical)
                        .focused(isEditing)
                        .lineLimit(2 ... 5)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.vertical, 14)
            .accessibilityIdentifier(identifier)
            MicrophoneButton(phase: draft.phase, isReady: canListen) { next in
                if next == .tap || next == .hold { isEditing.wrappedValue = false }
                touch(next)
            }
            .padding(.bottom, 6)
        }
        .padding(.leading, KitMetrics.rowInset)
        .padding(.trailing, 6)
    }

    @ViewBuilder private var words: some View {
        if draft.text.isEmpty, draft.partial.isEmpty {
            Text(draft.phase.waitingLine ?? spokenPrompt)
                .foregroundStyle(palette.textSecondary.color)
                .lineLimit(2 ... 5)
        } else {
            Text(Self.shown(final: draft.text, tentative: draft.shownPartial))
                .lineLimit(2 ... 5)
                .truncationMode(.head)
        }
    }

    static func shown(final: String, tentative: String) -> AttributedString {
        var words = AttributedString(final)
        words.foregroundColor = palette.textPrimary.color
        var later = AttributedString(tentative)
        later.foregroundColor = palette.textSecondary.color
        return words + later
    }
}

extension AskDraft.Phase {
    var waitingLine: LocalizedStringResource? {
        switch self {
        case .idle, .listening: nil
        case .preparing: "Starting the microphone…"
        case .finishing: "One moment…"
        }
    }
}

struct MicrophoneButton: View {
    let phase: AskDraft.Phase
    let isReady: Bool
    let touch: (MicrophoneTouch) -> Void

    @ScaledMetric(relativeTo: .body) private var size: CGFloat = 44

    private static let largest: CGFloat = 60

    private var isOpen: Bool {
        phase == .listening
    }

    private var name: LocalizedStringResource {
        switch phase {
        case .idle: "Speak"
        case .preparing: "Cancel"
        case .listening, .finishing: "Done"
        }
    }

    var body: some View {
        ZStack {
            Circle().fill(isOpen ? KitTint.red.color : palette.badge.color)
            switch phase {
            case .idle: Image(systemName: "mic.fill").foregroundStyle(palette.textBadge.color)
            case .listening: Image(systemName: "stop.fill").foregroundStyle(.white)
            case .preparing, .finishing: ProgressView()
            }
        }
        .font(.system(size: min(size, Self.largest) * 0.42, weight: .semibold))
        .frame(width: min(size, Self.largest), height: min(size, Self.largest))
        .contentShape(.circle)
        .gesture(MicrophoneTap(touch: touch))
        .gesture(MicrophonePress(touch: touch))
        .opacity(isReady || phase != .idle ? 1 : 0.4)
        .allowsHitTesting(isReady || phase != .idle)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(name))
        .accessibilityAddTraits(phase == .idle ? [.isButton, .startsMediaSession] : .isButton)
        .accessibilityAction { touch(.tap) }
        .disabled(!isReady && phase == .idle)
        .accessibilityIdentifier("voice.microphone")
    }
}

private struct MicrophoneTap: UIGestureRecognizerRepresentable {
    let touch: (MicrophoneTouch) -> Void

    func makeUIGestureRecognizer(context _: Context) -> UITapGestureRecognizer {
        UITapGestureRecognizer()
    }

    func handleUIGestureRecognizerAction(_ recognizer: UITapGestureRecognizer, context _: Context) {
        if recognizer.state == .ended {
            touch(.tap)
        }
    }
}

private struct MicrophonePress: UIGestureRecognizerRepresentable {
    private static let reach: CGFloat = 60

    let touch: (MicrophoneTouch) -> Void

    func makeUIGestureRecognizer(context _: Context) -> UILongPressGestureRecognizer {
        let press = UILongPressGestureRecognizer()
        press.minimumPressDuration = VoiceTiming.hold / .seconds(1)
        press.allowableMovement = Self.reach
        return press
    }

    func handleUIGestureRecognizerAction(_ recognizer: UILongPressGestureRecognizer, context _: Context) {
        switch recognizer.state {
        case .began: touch(.hold)
        case .ended: touch(.lift)
        case .cancelled: touch(.lost)
        default: break
        }
    }
}
