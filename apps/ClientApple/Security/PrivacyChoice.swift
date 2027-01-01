import Foundation

enum CoverStrength: String, CaseIterable, Equatable, Sendable {
    case soft
    case strong
    case plain
}

enum MacActionBiometricPolicy: String, CaseIterable, Equatable, Sendable {
    case oncePerSession
    case off
    case everyAction
}

enum PrivacyLevel: String, CaseIterable, Equatable, Sendable {
    case relaxed
    case `private`
    case strict

    var choice: PrivacyChoice {
        switch self {
        case .relaxed:
            PrivacyChoice(cover: .soft, hasAppLock: false, actions: .oncePerSession, confirmsWindowButtons: false)
        case .private:
            PrivacyChoice(cover: .strong, hasAppLock: true, actions: .oncePerSession, confirmsWindowButtons: false)
        case .strict:
            PrivacyChoice(cover: .plain, hasAppLock: true, actions: .everyAction, confirmsWindowButtons: true)
        }
    }

    static func levelOf(_ choice: PrivacyChoice) -> PrivacyLevel? {
        allCases.first { $0.choice == choice }
    }
}

struct PrivacyChoice: Equatable, Sendable {
    var cover: CoverStrength
    var hasAppLock: Bool
    var actions: MacActionBiometricPolicy
    var confirmsWindowButtons: Bool

    init(cover: CoverStrength, hasAppLock: Bool, actions: MacActionBiometricPolicy, confirmsWindowButtons: Bool) {
        self.cover = cover
        self.hasAppLock = hasAppLock
        self.actions = actions
        self.confirmsWindowButtons = confirmsWindowButtons
    }

    init(cover: CoverStrength?, hasAppLock: Bool, actions: MacActionBiometricPolicy, confirmsWindowButtons: Bool) {
        let asksEachTime = actions == .everyAction && confirmsWindowButtons
        let fitting: CoverStrength = switch (hasAppLock, asksEachTime) {
        case (false, _): .soft
        case (true, false): .strong
        case (true, true): .plain
        }
        self.init(
            cover: cover ?? fitting,
            hasAppLock: hasAppLock,
            actions: actions,
            confirmsWindowButtons: confirmsWindowButtons
        )
    }

    var level: PrivacyLevel? {
        PrivacyLevel.levelOf(self)
    }

    var takesPasscode: Bool {
        hasAppLock && actions == .oncePerSession
    }

    func isLower(than other: PrivacyChoice) -> Bool {
        cover.rank < other.cover.rank
            || (!hasAppLock && other.hasAppLock)
            || asksLessBeforeMacActions(than: other)
    }

    func asksLessBeforeMacActions(than other: PrivacyChoice) -> Bool {
        actions.rank < other.actions.rank || (!confirmsWindowButtons && other.confirmsWindowButtons)
    }
}

extension PrivacyLevel {
    var title: LocalizedStringResource {
        switch self {
        case .relaxed: "Relaxed"
        case .private: "Private"
        case .strict: "Strict"
        }
    }

    func summary(checkName: String) -> LocalizedStringResource {
        switch self {
        case .relaxed: "Soft blur when you leave. \(checkName) once per visit, before Vetro acts on your Mac."
        case .private: "Strong blur. \(checkName) also each time you open Vetro."
        case .strict: "Nothing of your Mac shows. \(checkName) before each approval, password and unlock."
        }
    }
}

extension CoverStrength {
    var title: LocalizedStringResource {
        switch self {
        case .soft: "Soft Blur"
        case .strong: "Strong Blur"
        case .plain: "Plain Page"
        }
    }
}

extension MacActionBiometricPolicy {
    var title: LocalizedStringResource {
        switch self {
        case .oncePerSession: "Once per Visit"
        case .off: "Never"
        case .everyAction: "Every Time"
        }
    }

    var summary: LocalizedStringResource {
        switch self {
        case .oncePerSession:
            """
            One check is enough until you leave Vetro. \
            Unlocking it with Face ID or Touch ID counts, the passcode doesn’t.
            """
        case .off:
            """
            One tap is enough. While Vetro is open, anybody can approve requests, \
            fill your Mac password and unlock your Mac.
            """
        case .everyAction:
            "Asks before each approval, password and unlock."
        }
    }
}

private extension CoverStrength {
    var rank: Int {
        switch self {
        case .soft: 0
        case .strong: 1
        case .plain: 2
        }
    }
}

private extension MacActionBiometricPolicy {
    var rank: Int {
        switch self {
        case .off: 0
        case .oncePerSession: 1
        case .everyAction: 2
        }
    }
}
