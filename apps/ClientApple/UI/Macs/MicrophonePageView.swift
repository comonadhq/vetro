import CoreProtocol
import NetworkAdapters
import SwiftUI

private let palette = KitPalette.standard

struct MicrophonePage: Equatable {
    enum Action: Equatable {
        case cancel, stop, talkAgain, done, allowInSettings
        case download(String)
    }

    let title: LocalizedStringResource
    var hint: LocalizedStringResource?
    let action: Action

    init(_ phase: LentMicrophone.Phase, on mac: String, speaksEnglish: Bool = true) {
        switch phase {
        case .off:
            (title, action) = (MicrophoneText.title, .talkAgain)
        case .dialing:
            (title, action) = ("Connecting to \(mac)...", .cancel)
        case .askIsOff:
            (title, action) = (MicrophoneText.askIsOff(on: mac), .cancel)
        case .starting:
            (title, action) = ("Starting the microphone…", .cancel)
        case .listening(.working):
            (title, action) = (MicrophoneText.working(mac), .stop)
        case .listening(.lookAtMac), .listening(.askIsOff):
            (title, action) = (MicrophoneText.needsAHand(mac), .stop)
        case .listening(.listening):
            (title, action) = (MicrophoneText.listening(for: mac), .stop)
            hint = speaksEnglish ? MicrophoneText.tryNotes : MicrophoneText.tryAButton(on: mac)
        case let .ended(end):
            (title, action) = (end.sentence(about: mac), end.action)
        }
    }
}

private extension LentMicrophone.End {
    var action: MicrophonePage.Action {
        switch self {
        case .voice(.permissionDenied): .allowInSettings
        case let .voice(.needsDownload(name)): .download(name)
        case .refused(.hostTooOld), .refused(.otherVersion), .refused(.removedFromHost): .done
        case .voice, .mac, .refused, .askStayedOff, .lost: .talkAgain
        }
    }

    func sentence(about mac: String) -> LocalizedStringResource {
        switch self {
        case let .voice(error): error.userMessage
        case let .mac(end): end.sentence(about: mac)
        case let .refused(refusal): refusal.sentence(about: mac)
        case .askStayedOff: MicrophoneText.askStayedOff(on: mac)
        case .lost: MicrophoneText.lost(mac)
        }
    }
}

private extension MacEar.End {
    func sentence(about mac: String) -> LocalizedStringResource {
        switch self {
        case .stopped: MicrophoneText.stopped(by: mac)
        case .quiet: DictationCancellationReason.quiet.sentence
        case .locked: MicrophoneText.locked(mac)
        case .passwordField: MicrophoneText.passwordField(on: mac)
        case .viewOnly: MicrophoneText.viewOnly(on: mac)
        case .controlled: MicrophoneText.controlled(mac)
        case .lookAtMac: MicrophoneText.notNow(mac)
        }
    }
}

private extension WordLineAnswer.Refusal {
    func sentence(about mac: String) -> LocalizedStringResource {
        switch self {
        case .noAnswer: MicrophoneText.lost(mac)
        case .noLocalWay: MicrophoneText.noLocalWay(to: mac)
        case .busy: MicrophoneText.busy(mac)
        case .removedFromHost: RouteAuthFailureReason.hostRejectedClientKey.localizedDetail
        case .hostTooOld: MicrophoneText.olderMac
        case .otherVersion: RouteUnreachableReason.differentAppVersion.localizedDetail
        }
    }
}

struct MicrophonePageView: View {
    let store: WorkspaceStore
    let host: PairedHostRecord
    var onBack: (() -> Void)?

    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var typeSize

    private var microphone: LentMicrophone {
        store.lentMicrophone
    }

    private var page: MicrophonePage {
        MicrophonePage(microphone.phase, on: host.hostName, speaksEnglish: microphone.speaksEnglish)
    }

    private var isOpen: Bool {
        microphone.isOpen
    }

    var body: some View {
        KitSheet(title: MicrophoneText.title, onBack: onBack, onClose: { dismiss() }, content: {
            KitScrollPage {
                VStack(spacing: 14) {
                    if !hasHelpCard {
                        Text(page.title)
                            .kitType(.question)
                            .foregroundStyle(palette.textPrimary.color)
                            .accessibilityIdentifier("microphone.state")
                    }
                    if isOpen, !microphone.words.isEmpty {
                        Text(verbatim: microphone.words)
                            .font(.title2)
                            .foregroundStyle(palette.textPrimary.color)
                            .accessibilityIdentifier("microphone.words")
                    } else if let hint = page.hint {
                        Text(hint)
                            .font(.body)
                            .foregroundStyle(palette.textSecondary.color)
                    }
                }
                .multilineTextAlignment(.center)
                .frame(maxWidth: .infinity)
                .padding(.top, 32)
                help
                if typeSize.isAccessibilitySize { promise }
            }
            .safeAreaBar(edge: .bottom, spacing: 0) { bottom }
        })
        .kitAnnouncing(isOpen ? nil : page.title)
        .task { start() }
        .onDisappear { microphone.stop() }
    }

    @ViewBuilder
    private var help: some View {
        switch page.action {
        case .allowInSettings:
            RefusedMicrophoneCard()
        case .download:
            if let missingFile { VoiceFileCard(store: store, file: missingFile) }
        case .cancel, .stop, .talkAgain, .done:
            EmptyView()
        }
    }

    private var missingFile: VoiceFile? {
        guard case let .download(name) = page.action else { return nil }
        return VoiceFile(missing: name, download: store.productivity.dictationDownload)
    }

    private var hasHelpCard: Bool {
        page.action == .allowInSettings || missingFile != nil
    }

    private var promise: some View {
        Text(MicrophoneText.promise(for: host.hostName))
            .kitType(.note)
            .foregroundStyle(palette.textSecondary.color)
            .multilineTextAlignment(.center)
            .frame(maxWidth: .infinity)
    }

    private var bottom: some View {
        VStack(spacing: 14) {
            LentMicrophoneButton(title: buttonTitle, isOpen: isOpen, isWaiting: page.action == .cancel, action: press)
            if !typeSize.isAccessibilitySize { promise }
        }
        .frame(maxWidth: KitMetrics.sheetWidth)
        .padding(.horizontal, KitMetrics.rowInset)
        .padding(.vertical, 12)
        .frame(maxWidth: .infinity)
        .background { KitBottomEdge() }
    }

    private var buttonTitle: LocalizedStringResource {
        switch page.action {
        case .cancel: "Cancel"
        case .stop: "Stop"
        case .done: "Done"
        case .talkAgain, .allowInSettings, .download: MicrophoneText.talkAgain
        }
    }

    private func press() {
        switch page.action {
        case .cancel, .stop, .done: dismiss()
        case .talkAgain, .allowInSettings, .download: start()
        }
    }

    private func start() {
        microphone.start(on: host, in: store)
    }
}

private struct LentMicrophoneButton: View {
    let title: LocalizedStringResource
    let isOpen: Bool
    let isWaiting: Bool
    let action: () -> Void

    @ScaledMetric(relativeTo: .body) private var size: CGFloat = 72

    private static let largest: CGFloat = 96

    var body: some View {
        Button(action: action) {
            VStack(spacing: 8) {
                ZStack {
                    Circle().fill(isOpen ? KitTint.red.color : palette.badge.color)
                    if isWaiting {
                        ProgressView()
                    } else {
                        Image(systemName: isOpen ? "stop.fill" : "mic.fill")
                            .foregroundStyle(isOpen ? .white : palette.textBadge.color)
                    }
                }
                .font(.system(size: min(size, Self.largest) * 0.4, weight: .semibold))
                .frame(width: min(size, Self.largest), height: min(size, Self.largest))
                Text(title)
                    .font(.body.weight(.semibold))
                    .foregroundStyle(palette.textPrimary.color)
            }
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(title))
        .accessibilityAddTraits(isOpen || isWaiting ? .isButton : [.isButton, .startsMediaSession])
        .accessibilityIdentifier("microphone.button")
    }
}

struct LendMicrophoneRow: View {
    let store: WorkspaceStore
    let host: PairedHostRecord

    var body: some View {
        if store.canLendMicrophone(to: host) {
            KitRow(
                glyph: VetroFunction.useAsMicrophone.glyph,
                title: MicrophoneText.title,
                subtitle: MicrophoneText.line
            ) {
                store.openPage = .macDetailsPage(host, .microphone)
            }
            .accessibilityHint(Text(verbatim: host.hostName))
            .accessibilityIdentifier("lobby.useAsMicrophone")
        }
    }
}
