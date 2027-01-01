import Foundation
import Testing
@testable import VetroClient

@Suite("One Privacy setting has three levels")
struct PrivacyChoiceTests {
    private static let everyChoice: [PrivacyChoice] = CoverStrength.allCases.flatMap { cover in
        [false, true].flatMap { lock in
            MacActionBiometricPolicy.allCases.flatMap { actions in
                [false, true].map {
                    PrivacyChoice(cover: cover, hasAppLock: lock, actions: actions, confirmsWindowButtons: $0)
                }
            }
        }
    }

    @Test("A new person starts with Relaxed, a soft blur and no App Lock [control:privacy-default]")
    func relaxedIsTheDefault() {
        let fresh = PrivacyChoice(cover: nil, hasAppLock: false, actions: .oncePerSession, confirmsWindowButtons: false)
        #expect(fresh.level == .relaxed)
        #expect(fresh.cover == .soft)
    }

    @Test("Each level gives its own choice, and the choice gives the level back [control:privacy-levels]")
    func levelsRoundTrip() {
        for level in PrivacyLevel.allCases {
            #expect(level.choice.level == level)
        }
        #expect(PrivacyLevel.relaxed.choice.hasAppLock == false)
        #expect(PrivacyLevel.private.choice == PrivacyChoice(
            cover: .strong, hasAppLock: true, actions: .oncePerSession, confirmsWindowButtons: false
        ))
        #expect(PrivacyLevel.strict.choice == PrivacyChoice(
            cover: .plain, hasAppLock: true, actions: .everyAction, confirmsWindowButtons: true
        ))
        #expect(Self.everyChoice.filter { $0.level != nil }.count == PrivacyLevel.allCases.count)
    }

    @Test(
        "An update keeps each saved choice, and App Lock gets the strong cover [control:privacy-choice-never-lowers]"
    )
    func anUpdateNeverLowers() {
        for lock in [false, true] {
            for actions in MacActionBiometricPolicy.allCases {
                for windows in [false, true] {
                    let updated = PrivacyChoice(
                        cover: nil, hasAppLock: lock, actions: actions, confirmsWindowButtons: windows
                    )
                    #expect(updated.hasAppLock == lock)
                    #expect(updated.actions == actions)
                    #expect(updated.confirmsWindowButtons == windows)
                    #expect(!lock || updated.cover != .soft)
                }
            }
        }
        let presentAppLock = PrivacyChoice(
            cover: nil, hasAppLock: true, actions: .oncePerSession, confirmsWindowButtons: false
        )
        #expect(presentAppLock.level == .private)
    }

    @Test("Each step down is lower, and no choice is lower than itself [control:privacy-lower-asks]")
    func lowerIsAnOrder() {
        #expect(PrivacyLevel.relaxed.choice.isLower(than: PrivacyLevel.private.choice))
        #expect(PrivacyLevel.private.choice.isLower(than: PrivacyLevel.strict.choice))
        #expect(!PrivacyLevel.strict.choice.isLower(than: PrivacyLevel.relaxed.choice))
        for choice in Self.everyChoice {
            #expect(!choice.isLower(than: choice))
            for other in Self.everyChoice where !choice.isLower(than: other) && !other.isLower(than: choice) {
                #expect(choice == other)
            }
        }
    }

    @Test("A mixed change that lowers one part counts as lower [control:privacy-lower-mixed]")
    func oneLowerPartIsEnough() {
        let present = PrivacyChoice(cover: .soft, hasAppLock: true, actions: .off, confirmsWindowButtons: false)
        let next = PrivacyChoice(cover: .plain, hasAppLock: false, actions: .everyAction, confirmsWindowButtons: true)
        #expect(next.isLower(than: present))
        #expect(present.isLower(than: next))
    }

    @Test("The line about Once per Visit says that the passcode does not count [control:privacy-visit-words]")
    func visitSaysWhatCounts() {
        let line = String(localized: MacActionBiometricPolicy.oncePerSession.summary)
        #expect(line.contains("Face ID or Touch ID counts") && line.contains("passcode doesn’t"), "\(line)")
    }

    @Test("The warning about Never names each thing that one tap can do [control:privacy-never-words]")
    func neverNamesWhatOneTapCanDo() {
        let warning = String(localized: MacActionBiometricPolicy.off.summary)
        for action in ["approve requests", "fill your Mac password", "unlock your Mac"] {
            #expect(warning.contains(action), "\(warning)")
        }
    }
}
