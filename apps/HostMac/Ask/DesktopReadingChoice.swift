enum DesktopReadingChoice: Hashable {
    case labels
    case scan
    case explain(DesktopExplanation.Input)

    var needsPicture: Bool {
        switch self {
        case .labels, .explain(.text): false
        case .scan, .explain: true
        }
    }

    var title: String {
        switch self {
        case .labels: "Read Visible Text"
        case .scan: "Scan Window Image Once"
        case let .explain(input): input.rawValue
        }
    }

    var identifier: String {
        switch self {
        case .labels: "desktopAsk.read"
        case .scan: "desktopAsk.scan"
        case let .explain(input): input.identifier
        }
    }

    func detail(model: String) -> String {
        switch self {
        case .labels: "Read visible labels and image descriptions. Vetro skips editable fields."
        case .scan: "Find words in one picture of this window."
        case .explain(.text): "\(model) uses visible text on this Mac. Vetro skips editable fields."
        case .explain(.scan): "\(model) receives only the words recognized in one picture."
        case .explain(.image): "\(model) examines one picture of this window on your Mac."
        case .explain(.vision): "Qwen Vision examines one picture on this Mac."
        case .explain(.locate): "Qwen Vision suggests a location for you to check. Vetro won’t click it."
        case .explain(.colors): "Check solid colors and shapes in one picture without an AI model."
        }
    }
}

extension DesktopAsk {
    func readingChoices(on mac: HostSessionController) -> [DesktopReadingChoice] {
        guard phase == .readConsent, currentMode == .read, request != nil else { return [] }
        var choices: [DesktopReadingChoice] = [.labels]
        let explain = canExplain(on: mac)
        if explain { choices.append(.explain(.text)) }
        guard mac.screenRecordingChecker.isScreenRecordingGranted() else { return choices }
        choices.append(.scan)
        if canInspectColors(on: mac) { choices.append(.explain(.colors)) }
        if explain {
            choices.append(.explain(.scan))
            if mac.ask.services.assistant.provider == .builtIn, DesktopExplanation.hasVision {
                choices.append(.explain(.image))
            }
        }
        if let input = visionChoice(on: mac) { choices.append(.explain(input)) }
        return choices
    }

    func confirmReading(
        _ choice: DesktopReadingChoice, for original: Request, provider: AskProvider, on mac: HostSessionController
    ) async {
        guard request === original, mac.ask.services.assistant.provider == provider,
              readingChoices(on: mac).contains(choice) else { return }
        switch choice {
        case .labels, .scan: await inspect(on: mac, image: choice.needsPicture)
        case let .explain(input): await self.explain(on: mac, input: input)
        }
    }

    func readAgain(
        _ result: DesktopReading, for original: Request, provider: AskProvider, on mac: HostSessionController
    ) async {
        guard request === original, phase == .reading(result), explanation == nil, result.colors == nil,
              mac.ask.services.assistant.provider == provider else { return }
        await inspect(on: mac, image: result.isImage)
    }
}
