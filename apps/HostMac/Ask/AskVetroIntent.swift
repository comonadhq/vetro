import AppIntents
import CoreProtocol

@MainActor
enum AskIntentDoor {
    private struct Place {
        weak var mac: HostSessionController?
    }

    private static var place = Place()
    static var mac: HostSessionController? {
        get { place.mac }
        set { place.mac = newValue }
    }

    enum Refusal: Error, CustomLocalizedStringResourceConvertible {
        case notReady, tooLong

        var localizedStringResource: LocalizedStringResource {
            switch self {
            case .notReady: "Turn on Ask in Vetro for Mac, or finish the open request first."
            case .tooLong: "Use a shorter request."
            }
        }
    }

    static func draft(_ request: String, on mac: HostSessionController?) throws(Refusal) {
        guard let mac, mac.ask.isOn, mac.activeSessionID == nil, mac.currentInputBlock == nil else { throw .notReady }
        let desktop = mac.ask.services.desktop
        guard !desktop.isBusy, desktop.remaining.isEmpty, !desktop.draft.isRecording, !desktop.talk.isOn,
              !mac.ask.services.link.isPending else { throw .notReady }
        guard (try? AskText(request)) != nil else { throw .tooLong }
        desktop.reset()
        mac.ask.services.panel.show(mac)
        desktop.mode = mac.ask.services.assistant.showOnly ? .show : .review
        desktop.words = request
    }
}

struct AskVetroIntent: AppIntent {
    static let title: LocalizedStringResource = "Ask Vetro"
    static let description = IntentDescription(
        "Puts a request in the Ask bar of Vetro for Mac. You start it and approve each step there."
    )
    static let authenticationPolicy: IntentAuthenticationPolicy = .requiresAuthentication

    @Parameter(title: "Request", inputOptions: .init(multiline: false))
    var request: String

    @MainActor
    func perform() async throws -> some IntentResult {
        try AskIntentDoor.draft(request, on: AskIntentDoor.mac)
        return .result()
    }
}

struct AskVetroShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(
            intent: AskVetroIntent(),
            phrases: ["Ask \(.applicationName)"],
            shortTitle: "Ask Vetro",
            systemImageName: "sparkle.magnifyingglass"
        )
    }
}
