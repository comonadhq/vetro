import AskEngine
import CoreProtocol
import Foundation

struct AskSample: Sendable {
    let language: String
    let request: String
    let expected: String?
    let reading: ScreenReading
}

enum AskSamples {
    static func load(_ text: String) throws -> [AskSample] {
        var samples: [AskSample] = []
        for block in text.components(separatedBy: "\napp ").dropFirst() {
            var lines = block.split(separator: "\n").map(String.init)
            let app = try MenuApp(bundleID: FrontmostAppBundleID("com.example.sample"), name: lines.removeFirst())
            let requests = lines.filter { $0.contains(" = ") }
            let controls = lines.filter { !$0.contains(" = ") }.enumerated()
                .compactMap { control($0.offset, $0.element) }
            samples += requests.map { line in
                let parts = line.components(separatedBy: " = ")
                let request = parts[0].dropFirst(3)
                return AskSample(
                    language: String(line.prefix(2)),
                    request: String(request),
                    expected: parts[1] == "-" ? nil : parts[1],
                    reading: ScreenReading(app: app, controls: controls)
                )
            }
        }
        return samples
    }

    private static func control(_ id: Int, _ line: String) -> ScreenControl? {
        var words = line.split(separator: " ").map(String.init)
        let isInWebPage = words.first == "web"
        if isInWebPage {
            words.removeFirst()
        }
        let kinds: [String: AskTargetKind] = [
            "button": .button, "link": .link, "tab": .tab, "switch": .onOffSwitch, "menu": .menu, "field": .field,
            "text": .link
        ]
        guard let kind = kinds[words.removeFirst()] else {
            return nil
        }
        return ScreenControl(
            id: id,
            name: words.joined(separator: " "),
            kind: kind,
            isOn: kind == .onOffSwitch ? words.contains("On") : nil,
            isInWebPage: isInWebPage
        )
    }
}

enum AskVerdict: String, CaseIterable {
    case right
    case wrong
    case asked
    case abstained
    case refused
}

extension AskSample {
    func verdict(on finding: AskFinding) -> AskVerdict {
        switch finding {
        case let .step(control, _, _), let .finger(control, _), let .needsText(control, _), let .alreadySet(control):
            control.name == expected ? .right : .wrong
        case .choose: .asked
        case .nothing, .unclear, .stop: expected == nil ? .right : .abstained
        case .modelNotReady, .modelRefused: .refused
        }
    }
}
