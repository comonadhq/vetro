import Testing
@testable import VetroClient

@Suite("Phone Keyboard Text")
struct PhoneKeyboardTextTests {
    struct Change: Sendable {
        let from: String
        let to: String
        let effects: [PhoneKeyboardEffect]
    }

    @Test(
        "Each change of the phone text gives the shortest change on the Mac [control:phone-text-change]",
        arguments: [
            Change(from: "", to: "n", effects: [.type("n")]),
            Change(from: "", to: "naïve café 😀", effects: [.type("naïve café 😀")]),
            Change(from: "teh", to: "the ", effects: [.delete(count: 2), .type("he ")]),
            Change(from: "ab👨‍👩‍👧‍👦", to: "ab", effects: [.delete(count: 1)]),
            Change(from: "ab", to: "ab", effects: []),
            Change(from: "ab", to: "ab\n", effects: [.pressReturn]),
            Change(from: "teh", to: "the\n", effects: [.delete(count: 2), .type("he"), .pressReturn]),
            Change(from: "ab", to: "ab one\ntwo\n", effects: [.type(" one\ntwo\n")])
        ]
    )
    func changeGivesTheShortestChange(change: Change) {
        var text = PhoneKeyboardText()
        _ = text.settle(PhoneKeyboardText.neutralStart + change.from)
        #expect(text.settle(PhoneKeyboardText.neutralStart + change.to) == change.effects)
    }

    @Test("A Korean syllable goes to the Mac one time, when it is complete [control:phone-text-korean]")
    func koreanSyllableGoesOneTime() {
        var text = PhoneKeyboardText()
        let start = PhoneKeyboardText.neutralStart
        #expect(text.settle(start + "ㅎ").isEmpty)
        #expect(text.settle(start + "하").isEmpty)
        #expect(text.settle(start + "한").isEmpty)
        #expect(text.waitingSyllable == "한")
        #expect(text.settle(start + "하나") == [.type("하")])
        #expect(text.settle(start + "하나 ") == [.type("나 ")])
        #expect(text.settle(start + "하나 글").isEmpty)
        #expect(text.settle(start + "하나 글", isFinished: true) == [.type("글")])
        #expect(text.settle(start + "하나 글").isEmpty)
        #expect(text.waitingSyllable.isEmpty)
        #expect(text.settle(start + "하나 ") == [.delete(count: 1)])
    }

    @Test("A Delete in Korean text removes one character [control:phone-text-korean-delete]")
    func deleteInKoreanTextRemovesOneCharacter() {
        var text = PhoneKeyboardText()
        let start = PhoneKeyboardText.neutralStart
        _ = text.settle(start + "하나 ")
        #expect(text.settle(start + "하나") == [.delete(count: 1)])
        #expect(text.waitingSyllable.isEmpty)
        #expect(text.settle(start + "하") == [.delete(count: 1)])
    }

    @Test(
        "Scripts with stacked marks get each mark one time, and Delete removes one mark [control:phone-text-marks]",
        arguments: ["ที่", "น้ำ", "में", "بِّ", "שָׁ"]
    )
    func stackedMarksAreNotDoubled(word: String) {
        var text = PhoneKeyboardText()
        var typed = PhoneKeyboardText.neutralStart
        for scalar in word.unicodeScalars {
            typed.unicodeScalars.append(scalar)
            #expect(text.settle(typed) == [.type(String(scalar))])
        }
        for _ in word.unicodeScalars {
            typed.unicodeScalars.removeLast()
            #expect(text.settle(typed) == [.delete(count: 1)])
        }
    }

    @Test("Delete at the start of the phone text still deletes on the Mac [control:phone-text-delete-start]")
    func deleteAtTheStartReachesTheMac() {
        var text = PhoneKeyboardText()
        let shorter = String(PhoneKeyboardText.neutralStart.dropLast())
        #expect(text.settle(shorter) == [.delete(count: 1)])
        text.startAgain()
        #expect(text.settle("") == [.delete(count: PhoneKeyboardText.neutralStart.count)])
    }
}
