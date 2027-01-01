import CoreProtocol
import Foundation
import Testing

@Suite("The words of a lent iPhone")
struct WordLineTests {
    private static let phoneMessages: [PhoneWords] = [
        .prepares,
        .listens,
        .hears(words(1, "Open Notes")),
        .hears(words(.max, "", isFinal: true)),
        .hears(words(7, String(repeating: "é", count: 1024), isFinal: true))
    ] + PhoneWords.End.allCases.map(PhoneWords.closed)

    private static let macMessages: [MacEar] = MacEar.Show.allCases.map { show in
        .state(state(3, show))
    } + [.state(state(.max, .listening, dropsBefore: .max))] + MacEar.End.allCases.map(MacEar.ended)

    @Test("Each message comes back as it was, and no other bytes do [control:word-codec]")
    func messagesRoundTrip() throws {
        for message in Self.phoneMessages {
            let bytes = try message.encode()
            #expect(try PhoneWords.decode(bytes) == message)
            #expect(bytes.count <= WordLineLimits.maxMessageBytes)
            #expect(throws: ProtocolError.self) { try PhoneWords.decode(bytes + [0]) }
            #expect(throws: ProtocolError.self) { try PhoneWords.decode(bytes.dropLast()) }
            #expect(throws: ProtocolError.self) { try MacEar.decode(bytes) }
        }
        for message in Self.macMessages {
            let bytes = try message.encode()
            #expect(try MacEar.decode(bytes) == message)
            #expect(bytes.count <= WordLineLimits.maxMessageBytes)
            #expect(throws: ProtocolError.self) { try MacEar.decode(bytes + [0]) }
            #expect(throws: ProtocolError.self) { try MacEar.decode(bytes.dropLast()) }
            #expect(throws: ProtocolError.self) { try PhoneWords.decode(bytes) }
        }
    }

    @Test("The line knows no message of a Session [control:word-closed]")
    func sessionMessagesAreUnknown() throws {
        let requestID = UUID()
        let foreign: [ControlMessage] = try [
            .hello(HelloPayload(protocolVersion: 11, deviceName: "iPhone", supportsHEVC: true, features: .v1Baseline)),
            .lockMac(requestID: requestID),
            .sleepMac(requestID: requestID),
            .askRequest(id: requestID, .start(AskText("Open Notes")))
        ]
        for message in foreign {
            let bytes = try message.encode()
            #expect(throws: ProtocolError.self) { try PhoneWords.decode(bytes) }
            let frame = try WireFrame(channel: .control, payload: bytes).encode()
            #expect(throws: ProtocolError.self) { try PhoneWords.decode(frame) }
        }
        for tag in UInt8.min ... .max where !(1 ... 4).contains(tag) {
            #expect(throws: ProtocolError.self) { try PhoneWords.decode(Data([tag])) }
        }
        #expect(throws: ProtocolError.self) { try PhoneWords.decode(Data()) }
    }

    @Test("Words and languages have limits, and the words have no hidden characters [control:word-limits]")
    func valuesHaveLimits() {
        #expect(throws: ProtocolError.self) { try HeardWords(sentence: 0, text: "Open", isFinal: false) }
        #expect(throws: ProtocolError.self) {
            try HeardWords(sentence: 1, text: String(repeating: "a", count: 2049), isFinal: false)
        }
        #expect(throws: ProtocolError.self) { try HeardWords(sentence: 1, text: "Open\nNotes", isFinal: false) }
        #expect(throws: ProtocolError.self) { try MacEar.State(language: "", sentence: 1, show: .listening) }
        #expect(throws: ProtocolError.self) { try MacEar.State(language: "en US", sentence: 1, show: .listening) }
        #expect(throws: ProtocolError.self) {
            try MacEar.State(language: String(repeating: "a", count: 36), sentence: 1, show: .listening)
        }
        #expect(throws: ProtocolError.self) { try MacEar.State(language: "en-US", sentence: 0, show: .listening) }
        let long = String(repeating: "👩‍💻", count: 400)
        let clipped = HeardWords(sentence: 1, hearing: "Open\nNotes " + long, isFinal: false)
        #expect(clipped?.text.hasPrefix("Open Notes 👩‍💻") == true)
        #expect((clipped?.text.utf8.count ?? 0) <= WordLineLimits.maxTextBytes)
        #expect(clipped?.text.last == "👩‍💻")
        #expect(HeardWords(sentence: 0, hearing: "Open", isFinal: false) == nil)
    }

    @Test("A box keeps the last final text beside the newest text, and a repeat adds nothing [control:word-laws]")
    func boxKeepsFinalAndNewest() {
        let final: PhoneWords = .hears(words(1, "Open Notes", isFinal: true))
        let early: PhoneWords = .hears(words(2, "put"))
        let late: PhoneWords = .hears(words(2, "put it left"))
        #expect(box(.hears(words(1, "Open")), final, early, late).waiting == [final, late])
        #expect(box(final, late, late).waiting == [final, late])
        #expect(box(final, late, .listens).waiting == [final, .listens])
        #expect(box(.prepares, .listens, late).waiting == [late])
        #expect(box(early, final).waiting == [early, final])
        #expect(box(early, final, late).waiting == [final, late])
        let messages = Self.phoneMessages + [final, early, late]
        for first in messages {
            #expect(box(first, first) == box(first))
            for second in messages {
                #expect(box(first, second, second) == box(first, second))
                #expect(box(first, second).waiting.last == second)
                for third in messages {
                    #expect(box(first, second, third).waiting.count <= 3)
                }
            }
        }
        #expect(macBox(.state(state(1, .listening)), .state(state(2, .working))).waiting == [.state(state(
            2,
            .working
        ))])
        #expect(macBox(.state(state(1, .listening)), .ended(.stopped)).waiting == [.ended(.stopped)])
        var many = WordLineBox<PhoneWords>()
        for number in 1 ... 500 as ClosedRange<UInt32> {
            many.put(.hears(words(number, "a", isFinal: true)))
            many.put(.hears(words(501 - number, "b")))
            #expect(many.waiting.count <= 3)
        }
    }

    @Test("The final words of a cut wait beside the final words after it, before the goodbye [control:word-two-finals]")
    func boxKeepsTheFinalWordsOfACut() {
        let cut: PhoneWords = .hears(words(1, "Open Notes", isFinal: true))
        let now: PhoneWords = .hears(words(2, "put it left", isFinal: true))
        let next: PhoneWords = .hears(words(3, "", isFinal: true))
        #expect(box(.listens, cut, .hears(words(2, "put")), now, .closed(.stopped)).waiting == [
            cut, now, .closed(.stopped)
        ])
        #expect(box(cut, now, now).waiting == [cut, now])
        #expect(box(cut, now, next).waiting == [now, next])
        #expect(box(cut, next).waiting == [next])
        #expect(box(now, cut).waiting == [cut])
        #expect(box(.hears(words(.max, "", isFinal: true)), cut).waiting == [cut])
        var down = WordLineBox<PhoneWords>()
        for number in (1 ... 500 as ClosedRange<UInt32>).reversed() {
            down.put(.hears(words(number, "a", isFinal: true)))
            #expect(down.waiting.count == 1)
        }
    }

    @Test(
        "A stop waits behind the newest words when they have no final text yet [control:word-stop-partial]",
        arguments: [PhoneWords.End.stopped, .noMicrophone]
    )
    func stopKeepsTheNewestWords(end: PhoneWords.End) {
        let cut: PhoneWords = .hears(words(1, "Open Notes", isFinal: true))
        let now: PhoneWords = .hears(words(2, "put it left"))
        var waiting = box(cut, .hears(words(2, "put")), now, .closed(end), .closed(end))
        #expect(waiting.waiting == [cut, now, .closed(end)])
        var mac = MacWordLine()
        _ = mac.hear(.hears(words(1, "Open Notes")))
        mac.cut()
        var news: [MacWordLine.News] = []
        while let message = waiting.take() {
            if let heard = mac.hear(message) { news.append(heard) }
        }
        #expect(news == [.finished("Open Notes"), .text("put it left"), .closed(end, .init(newest: "put it left"))])
        let final: PhoneWords = .hears(words(2, "put it left now", isFinal: true))
        #expect(box(now, final, .closed(end)).waiting == [final, .closed(end)])
    }

    @Test("A phone that left takes its waiting words along, also after a stop [control:word-left-words]", arguments: [
        PhoneWords.End.left, .quiet, .fault
    ])
    func leavingEmptiesTheQueue(end: PhoneWords.End) {
        let cut: PhoneWords = .hears(words(1, "Open Notes", isFinal: true))
        let now: PhoneWords = .hears(words(2, "put it left", isFinal: true))
        let early: PhoneWords = .hears(words(3, "and"))
        #expect(box(cut, now, early, .closed(end)).waiting == [.closed(end)])
        #expect(box(cut, now, early, .closed(.stopped), .closed(end)).waiting == [.closed(end)])
    }

    @Test("The Mac hears one sentence at a time, and an old number does nothing [control:word-mac]")
    func macTakesSentences() {
        var mac = MacWordLine()
        #expect(mac.hear(.prepares) == nil)
        #expect(!mac.isMicrophoneOpen)
        #expect(mac.hear(.listens) == .opened)
        #expect(mac.hear(.listens) == nil)
        #expect(mac.hear(.hears(words(1, "Open"))) == .text("Open"))
        #expect(mac.hear(.hears(words(1, "Open"))) == nil)
        #expect(mac.hear(.hears(words(2, "Later"))) == nil)
        #expect(mac.hear(.hears(words(1, "Open Notes"))) == .text("Open Notes"))
        mac.cut()
        #expect(mac.sentence == 2)
        #expect(mac.hear(.hears(words(1, "Open Notes now"))) == nil)
        #expect(mac.hear(.hears(words(2, "and"))) == nil)
        #expect(mac.text == "and")
        #expect(mac.hear(.hears(words(1, "Open Notes", isFinal: true))) == .finished("Open Notes"))
        #expect(mac.hear(.hears(words(1, "Open Notes", isFinal: true))) == nil)
        #expect(mac.hear(.hears(words(1, "Open Mail"))) == nil)
        #expect(mac.hear(.hears(words(2, "and left"))) == .text("and left"))
    }

    @Test("With no final text, the Mac takes the text that it cut, one time [control:word-give-up]")
    func macGivesUpOnAFinalText() {
        var mac = MacWordLine()
        _ = mac.hear(.listens)
        _ = mac.hear(.hears(words(1, "Open")))
        mac.cut()
        _ = mac.hear(.hears(words(1, "Open and put it")))
        #expect(mac.giveUp() == "Open")
        #expect(mac.giveUp() == nil)
        #expect(mac.hear(.hears(words(1, "Open Notes", isFinal: true))) == nil)
        mac.cut()
        #expect(mac.giveUp()?.isEmpty == true)
        _ = mac.hear(.hears(words(3, "Stop")))
        mac.drop()
        #expect(mac.sentence == 4)
        #expect(mac.giveUp() == nil)
        #expect(mac.hear(.hears(words(3, "Stop", isFinal: true))) == nil)
    }

    @Test("A goodbye gives back the words of each sentence that no one used [control:word-rest]")
    func goodbyeGivesTheRest() {
        var mac = MacWordLine()
        _ = mac.hear(.hears(words(1, "Open")))
        mac.cut()
        _ = mac.hear(.hears(words(2, "put it left")))
        #expect(mac.rest == .init(cut: "Open", newest: "put it left"))
        var early = mac
        #expect(early.hear(.closed(.stopped)) == .closed(.stopped, .init(cut: "Open", newest: "put it left")))
        #expect(mac.hear(.hears(words(1, "Open Notes", isFinal: true))) == .finished("Open Notes"))
        #expect(mac.hear(.hears(words(2, "put it left", isFinal: true))) == nil)
        #expect(mac.hear(.closed(.stopped)) == .closed(.stopped, .init(newest: "put it left")))
        #expect(mac.hear(.closed(.stopped)) == nil)
    }

    @Test("After an end, no word acts on the Mac [control:word-mac-end]")
    func macIgnoresWordsAfterTheEnd() {
        for end in PhoneWords.End.allCases {
            var mac = MacWordLine()
            _ = mac.hear(.listens)
            _ = mac.hear(.hears(words(1, "Open")))
            #expect(mac.hear(.closed(end)) == .closed(end, .init(newest: "Open")))
            for message in Self.phoneMessages {
                #expect(mac.hear(message) == nil)
            }
            #expect(mac.text.isEmpty)
            #expect(!mac.isMicrophoneOpen)
        }
        var stopped = MacWordLine()
        _ = stopped.hear(.hears(words(1, "Open")))
        stopped.end()
        #expect(stopped.hear(.hears(words(1, "Open Notes"))) == nil)
        #expect(!stopped.isMicrophoneOpen)
    }

    @Test("Words alone open the microphone on the Mac side, also when the first news was lost [control:word-mac-open]")
    func wordsProveAnOpenMicrophone() {
        var mac = MacWordLine()
        #expect(mac.hear(.hears(words(1, "Open"))) == .opened)
        #expect(mac.isMicrophoneOpen)
        #expect(mac.text == "Open")
    }

    @Test("The phone opens its microphone one time, only after the Mac is ready [control:word-phone]")
    func phoneWaitsForTheMac() {
        var phone = PhoneWordLine()
        #expect(phone.hear(.state(Self.state(1, .askIsOff))).isEmpty)
        #expect(phone.show == .askIsOff)
        #expect(phone.hear(.state(Self.state(1, .listening))) == [.openMicrophone(language: "en-US")])
        #expect(phone.hear(.state(Self.state(1, .listening))).isEmpty)
        #expect(phone.hear(.state(Self.state(1, .working))).isEmpty)
        #expect(phone.show == .working)
        #expect(phone.hear(.state(Self.state(2, .working))) == [.cut])
        #expect(phone.sentence == 2)
        #expect(phone.hear(.state(Self.state(1, .listening))).isEmpty)
        #expect((phone.sentence, phone.show) == (2, .working))
        #expect(phone.hear(.state(Self.state(2, .lookAtMac))).isEmpty)
        #expect(phone.show == .lookAtMac)
    }

    @Test("Each end closes the microphone one time, and nothing opens it again [control:word-phone-end]")
    func phoneEndsOnce() {
        for end in MacEar.End.allCases {
            var phone = PhoneWordLine()
            _ = phone.hear(.state(Self.state(1, .listening)))
            #expect(phone.hear(.ended(end)) == [.closed(end)])
            for message in Self.macMessages {
                #expect(phone.hear(message).isEmpty)
            }
        }
        var left = PhoneWordLine()
        _ = left.hear(.state(Self.state(1, .listening)))
        left.end()
        #expect(left.hear(.state(Self.state(2, .listening))).isEmpty)
        #expect(left.hear(.ended(.stopped)).isEmpty)
        var turnedOff = PhoneWordLine()
        _ = turnedOff.hear(.state(Self.state(1, .listening)))
        #expect(turnedOff.hear(.state(Self.state(1, .askIsOff))) == [.closed(.lookAtMac)])
        var other = PhoneWordLine()
        _ = other.hear(.state(Self.state(1, .listening)))
        #expect(other.hear(.state(Self.state(1, .listening, "de-DE"))) == [.closed(.lookAtMac)])
    }

    private func box(_ messages: PhoneWords...) -> WordLineBox<PhoneWords> {
        messages.reduce(into: WordLineBox()) { $0.put($1) }
    }

    private func macBox(_ messages: MacEar...) -> WordLineBox<MacEar> {
        messages.reduce(into: WordLineBox()) { $0.put($1) }
    }

    private func state(_ sentence: UInt32, _ show: MacEar.Show, dropsBefore: UInt32 = 1) -> MacEar.State {
        Self.state(sentence, show, dropsBefore: dropsBefore)
    }

    private static func state(
        _ sentence: UInt32, _ show: MacEar.Show, _ language: String = "en-US", dropsBefore: UInt32 = 1
    ) -> MacEar.State {
        do {
            return try MacEar.State(language: language, sentence: sentence, dropsBefore: dropsBefore, show: show)
        } catch {
            preconditionFailure("\(error)")
        }
    }

    private func words(_ sentence: UInt32, _ text: String, isFinal: Bool = false) -> HeardWords {
        Self.words(sentence, text, isFinal: isFinal)
    }

    private static func words(_ sentence: UInt32, _ text: String, isFinal: Bool = false) -> HeardWords {
        do {
            return try HeardWords(sentence: sentence, text: text, isFinal: isFinal)
        } catch {
            preconditionFailure("\(error)")
        }
    }
}

extension WordLineTests {
    @Test("The phone keeps the words of a cut and drops the words of a drop [control:word-drop]")
    func dropIsNoCut() {
        var mac = MacWordLine()
        _ = mac.hear(.hears(words(1, "Open")))
        mac.cut()
        #expect((mac.sentence, mac.dropsBefore) == (2, 1))
        mac.drop()
        #expect((mac.sentence, mac.dropsBefore) == (3, 3))
        mac.cut()
        #expect((mac.sentence, mac.dropsBefore) == (4, 3))
        let states = [state(2, .working), state(3, .listening, dropsBefore: 3), state(4, .working, dropsBefore: 3)]
        #expect(effects(of: states) == [.cut, .drop, .cut])
        #expect(effects(of: [states[1], states[1], states[2]]) == [.drop, .cut])
        #expect(effects(of: [states[2], states[1]]) == [.drop])
        #expect(effects(of: [states[0], states[2]]) == [.cut, .drop])
        for dropped in [0, 3] as [UInt32] {
            #expect(throws: ProtocolError.self) {
                try MacEar.State(language: "en-US", sentence: 2, dropsBefore: dropped, show: .listening)
            }
        }
    }

    private func effects(of states: [MacEar.State]) -> [PhoneWordLine.Effect] {
        var phone = PhoneWordLine()
        _ = phone.hear(.state(state(1, .listening)))
        return states.flatMap { phone.hear(.state($0)) }
    }
}
