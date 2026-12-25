import Testing
@testable import VetroClient

@Suite("Keyboard Follow")
struct KeyboardFollowTests {
    private static let hidden = KeyboardFollow.Situation(isKeyboardShown: false, canOpen: true)
    private static let shown = KeyboardFollow.Situation(isKeyboardShown: true, canOpen: true)

    @Test(
        "A field opens the keyboard, and the end of the focus brings the old form back [control:keyboard-follow-field]"
    )
    func fieldOpensAndBlurCloses() {
        var follow = KeyboardFollow()
        follow.focusMoved(to: 1)
        #expect(follow.step(in: Self.hidden) == .open)
        #expect(follow.step(in: Self.shown) == nil)
        follow.focusMoved(to: 2)
        #expect(follow.step(in: Self.shown) == nil)
        follow.focusMoved(to: nil)
        #expect(follow.step(in: Self.shown) == .close)
        #expect(follow.step(in: Self.hidden) == nil)
    }

    @Test("A keyboard that the person opened stays when the focus leaves [control:keyboard-follow-person]")
    func keyboardOfThePersonStays() {
        var follow = KeyboardFollow()
        follow.personChangedKeyboard(isShown: true)
        follow.focusMoved(to: 1)
        #expect(follow.step(in: Self.shown) == nil)
        follow.focusMoved(to: nil)
        #expect(follow.step(in: Self.shown) == nil)

        follow.focusMoved(to: 2)
        #expect(follow.step(in: Self.hidden) == .open)
        follow.personChangedKeyboard(isShown: true)
        follow.focusMoved(to: nil)
        #expect(follow.step(in: Self.shown) == nil)
    }

    @Test("A keyboard that the person closed stays closed until the next field [control:keyboard-follow-closed]")
    func closedKeyboardWaitsForTheNextField() {
        var follow = KeyboardFollow()
        follow.focusMoved(to: 1)
        #expect(follow.step(in: Self.hidden) == .open)
        follow.personChangedKeyboard(isShown: false)
        follow.focusMoved(to: 1)
        #expect(follow.step(in: Self.hidden) == nil)
        follow.focusMoved(to: 2)
        #expect(follow.step(in: Self.hidden) == .open)
    }

    @Test("Nothing opens while the phone may not open a keyboard")
    func blockedPhoneOpensNothing() {
        var follow = KeyboardFollow()
        follow.focusMoved(to: 1)
        #expect(follow.step(in: KeyboardFollow.Situation(isKeyboardShown: false, canOpen: false)) == nil)
        #expect(follow.step(in: Self.hidden) == .open)
    }
}
