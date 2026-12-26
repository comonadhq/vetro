import CoreProtocol
import Darwin
import Security

struct MacPromptNews {
    static let mostQuestions = 3
    static let time = Duration.seconds(60)

    private var reported: OpenMacPrompt?
    private var times: [ContinuousClock.Instant] = []

    mutating func take(_ open: OpenMacPrompt?, at now: ContinuousClock.Instant) -> OpenMacPrompt? {
        guard let open, open.prompt == .question, open != reported else {
            reported = open
            return open
        }
        times.removeAll { now - $0 >= Self.time }
        if times.count < Self.mostQuestions {
            times.append(now)
            reported = open
        } else if reported?.prompt != .question {
            reported = nil
        }
        return reported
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
