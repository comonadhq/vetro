#if os(macOS)
    import CoreGraphics
    import CoreProtocol
    import Synchronization
    import Testing
    @testable import InputEngine

    @MainActor
    @Suite("The Signs of a Password on the Layout of the Mac")
    struct PasswordLayoutTests {
        private static let signs = (UInt8(0x20) ... 0x7E).map { Character(UnicodeScalar($0)) }

        @Test(
            "Each sign of a password arrives alone, also before a letter [control:password-dead-key]",
            arguments: ["US", "German", "French", "Spanish-ISO"]
        )
        func eachSignArrivesAlone(name: String) throws {
            let mac = try SystemLayout(name)
            for sign in Self.signs {
                let text = "\(sign)a\(sign)\(sign)e \(sign)"
                let (reports, fallbacks) = try Self.type(text, on: mac.signs)
                #expect(mac.text(of: reports) == text, "\(sign) on \(name)")
                #expect(fallbacks == 0, "\(sign) on \(name)")
                #expect(reports.last == .some(.neutral))
            }
        }

        @Test(
            "A sign that the map has is the sign that its keys give [control:password-sign-law]",
            arguments: [
                "British", "French-PC", "Belgian", "SwissGerman", "Italian", "Portuguese", "USInternational-PC",
                "Turkish-QWERTY", "Dvorak", "Swedish-Pro", "Czech", "Vietnamese"
            ]
        )
        func mapGivesTheSign(name: String) throws {
            let mac = try SystemLayout(name)
            for sign in Self.signs {
                let (reports, fallbacks) = try Self.type("\(sign)", on: mac.signs)
                #expect(fallbacks == (reports.isEmpty ? 2 : 0), "\(sign) on \(name)")
                #expect(reports.isEmpty || mac.text(of: reports) == String(sign), "\(sign) on \(name)")
            }
        }

        @Test("A German ^ is its dead key and Space, and a letter stays one key [control:password-dead-key-space]")
        func deadKeyGetsASpace() throws {
            let mac = try SystemLayout("German")
            let space = KeyboardReportState(usages: [0x2C])
            #expect(try Self.type("^", on: mac.signs).reports == [
                KeyboardReportState(usages: [0x64]), .neutral, space, .neutral
            ])
            #expect(try Self.type("a", on: mac.signs).reports == [KeyboardReportState(usages: [0x04]), .neutral])
        }

        @Test(
            "A release that fails sends no sign again, and a press that fails does [control:password-failed-release]",
            arguments: [(1, 0), (3, 0), (5, 0), (0, 1), (4, 1)]
        )
        func failedReleaseSendsNoSignAgain(failing: Int, signsSentAgain: Int) throws {
            let mac = try SystemLayout("German")
            let keyboard = KeyboardLog(failing: failing)
            let (reports, fallbacks) = try Self.type("^a", on: mac.signs, with: keyboard)
            #expect(fallbacks == signsSentAgain * 2)
            #expect(mac.text(of: reports).count == 2 - signsSentAgain)
            #expect(reports.last == .some(.neutral))
        }

        private static func type(
            _ text: String,
            on signs: ASCIICapableLayoutMap,
            with keyboard: KeyboardLog = KeyboardLog()
        ) throws -> (reports: [KeyboardReportState?], fallbacks: Int) {
            let fallbacks = Mutex(0)
            let injector = CGEventInjector(
                virtualKeyboard: keyboard,
                layoutMapProvider: { signs },
                postKeyboardCGEvent: { _ in fallbacks.withLock { $0 += 1 } }
            )
            try injector.inject(.unicodeText(text), secureInputActive: true)
            return (keyboard.states, fallbacks.withLock(\.self))
        }
    }
#endif
