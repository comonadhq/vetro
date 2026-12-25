import CoreProtocol
import Testing

@Suite("Typed Text")
struct TypedTextTests {
    @Test(
        "Typed text keeps characters, tabs and line breaks, and holds no hidden key [control:typed-text-clean]",
        arguments: [
            ("a\r\nb\rc\u{2028}d\u{2029}e\u{85}f\ng", "a\nb\nc\nd\ne\nf\ng"),
            ("one\n\ntwo\tthree", "one\n\ntwo\tthree"),
            ("a\u{1B}b\u{3}c\u{8}d\u{7F}e\u{19}f\u{F700}g\u{F747}h", "abcdefgh"),
            ("naïve e\u{301} 👨‍👩‍👧‍👦 \u{F8FF}", "naïve e\u{301} 👨‍👩‍👧‍👦 \u{F8FF}")
        ]
    )
    func cleanTextHoldsNoHiddenKey(raw: String, clean: String) {
        #expect(Array(TypedText.clean(raw).utf16) == Array(clean.utf16))
        #expect(Array(TypedText.clean(clean).utf16) == Array(clean.utf16))
    }

    @Test(
        "A line break never starts a longer piece, and each piece keeps its order [control:typed-text-pieces]",
        arguments: [
            String(repeating: "abcdefghijabcdefghi\n", count: 3),
            String(repeating: "abcdefghijabcdefghij\n", count: 3),
            "a" + String(repeating: "\n", count: 45) + "b",
            "\nabc\tdef",
            String(repeating: "👨‍👩‍👧‍👦\n", count: 5),
            String(repeating: "e\u{301}", count: 30)
        ],
        [20, 25]
    )
    func lineBreakNeverStartsALongerPiece(text: String, limit: Int) {
        let pieces = TypedText.pieces(of: text, limit: limit) { $0.utf16.count }
        #expect(Array(pieces.joined().utf16) == Array(text.utf16))
        for piece in pieces {
            #expect(piece.utf16.count <= limit)
            #expect(piece.count == 1 || !["\n", "\t"].contains(piece.first))
        }
        #expect(pieces.map(\.count).reduce(0, +) == text.count)
    }

    @Test(
        "A blank line moves to the next piece with the letter before it [control:typed-text-blank-line]",
        arguments: [
            ("abcdefghi\n\nnext", ["abcdefgh", "i\n\nnext"]),
            ("abcdefgh\n\n\nnext", ["abcdefg", "h\n\n\nnext"]),
            ("abcdefgh\t\n\tnext", ["abcdefg", "h\t\n\tnext"]),
            ("a\n\n\n\n\n\n\n\n\n\nb", ["a\n\n\n\n\n\n\n\n\n", "\n", "b"])
        ]
    )
    func blankLineStaysBehindItsLetter(text: String, pieces: [String]) {
        #expect(TypedText.pieces(of: text, limit: 10) { $0.utf16.count } == pieces)
    }

    @Test("A character that is longer than a piece is split between its scalars, and no space gives no piece")
    func longCharacterIsSplit() {
        let family = "👨‍👩‍👧‍👦"
        let pieces = TypedText.pieces(of: family, limit: 5) { $0.utf16.count }
        #expect(pieces.joined() == family)
        #expect(pieces.allSatisfy { $0.utf16.count <= 5 })
        #expect(TypedText.pieces(of: "abc", limit: 0) { $0.utf16.count }.isEmpty)
    }
}
