import CoreProtocol
import Darwin
import Security

struct MacPromptNews {
    static let mostQuestions = 3
    static let time = Duration.seconds(60)

    private var last: Int?
    private var times: [ContinuousClock.Instant] = []

    mutating func take(_ open: OpenMacPrompt?, at now: ContinuousClock.Instant) -> OpenMacPrompt? {
        guard let open, open.prompt == .question, open.window != last else {
            return open
        }
        times.removeAll { now - $0 >= Self.time }
        guard times.count < Self.mostQuestions else {
            return nil
        }
        times.append(now)
        last = open.window
        return open
    }
}

enum AppleProgram {
    static func isSigned(_ processID: pid_t) -> Bool {
        var code: SecCode?
        var rule: SecRequirement?
        let process = [kSecGuestAttributePid: processID] as CFDictionary
        guard SecCodeCopyGuestWithAttributes(nil, process, [], &code) == errSecSuccess, let code,
              SecRequirementCreateWithString("anchor apple" as CFString, [], &rule) == errSecSuccess, let rule
        else {
            return false
        }
        return SecCodeCheckValidity(code, [], rule) == errSecSuccess
    }
}
