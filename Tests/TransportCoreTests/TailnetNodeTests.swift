import Testing
@testable import TransportCore

@Suite("Tailnet Node Names, Stable Node IDs, Peer Paths, and the Client Start Rule")
struct TailnetNodeTests {
    @Test("A device name gives a lowercase label with the -vetro suffix in 63 bytes or fewer", arguments: [
        ("iPhone 17 Pro", "iphone-17-pro-vetro"),
        ("--Alex’s MacBook Pro (2)--", "alex-s-macbook-pro-2-vetro"),
        (String(repeating: "a", count: 80), String(repeating: "a", count: 57) + "-vetro"),
        (String(repeating: "a", count: 56) + " b", String(repeating: "a", count: 56) + "-vetro")
    ])
    func vetroNodeNameExamples(deviceName: String, expected: String) {
        #expect(TailnetNodeName.vetroNode(deviceName: deviceName).rawValue == expected)
    }

    @Test("Seeded random Unicode device names always give a valid label that ends in vetro")
    func vetroNodeNameProperty() throws {
        var generator = SeededGenerator(seed: 20_261_204)
        let names = Self.fixedDeviceNames + (0 ..< 2000).map { _ in Self.randomDeviceName(using: &generator) }
        for name in names {
            let label = TailnetNodeName.vetroNode(deviceName: name).rawValue
            let nameAlphanumerics = String(name.lowercased().filter(Self.isASCIIAlphanumeric))
            #expect(label.utf8.count <= 63, "\(name.debugDescription)")
            #expect(try TailnetNodeName(validating: label).rawValue == label, "\(name.debugDescription)")
            #expect(!label.contains("--"), "\(name.debugDescription)")
            if nameAlphanumerics.isEmpty {
                #expect(label == "vetro", "\(name.debugDescription)")
            } else {
                #expect(label.hasSuffix("-vetro"), "\(name.debugDescription)")
                let deviceAlphanumerics = String(label.dropLast("-vetro".count).filter { $0 != "-" })
                #expect(!deviceAlphanumerics.isEmpty, "\(name.debugDescription)")
                #expect(nameAlphanumerics.hasPrefix(deviceAlphanumerics), "\(name.debugDescription)")
            }
        }
    }

    @Test("A node name rejects empty, uppercase, an edge hyphen, a non-ASCII letter, other characters and 64 bytes")
    func nodeNameValidation() throws {
        let longest = String(repeating: "a", count: 63)
        #expect(try TailnetNodeName(validating: longest).rawValue == longest)
        let rejectedNames = [
            "", "Studio-vetro", "-studio", "studio-", "café-vetro", "stu_dio", String(repeating: "a", count: 64)
        ]
        for rejected in rejectedNames {
            #expect(throws: TailnetParseError.invalidNodeName(rejected)) {
                try TailnetNodeName(validating: rejected)
            }
        }
    }

    @Test("A stable node ID is 1 to 64 ASCII letters or digits")
    func stableNodeIDValidation() throws {
        let longest = String(repeating: "N", count: 64)
        #expect(try TailnetStableNodeID(validating: longest).rawValue == longest)
        #expect(try TailnetStableNodeID(validating: "7").rawValue == "7")
        for rejected in ["", String(repeating: "N", count: 65), "nodé7CNTRL", "node-7"] {
            #expect(throws: TailnetParseError.invalidStableNodeID(rejected)) {
                try TailnetStableNodeID(validating: rejected)
            }
        }
    }

    @Test(
        "A peer path comes from online state, then current address, then peer relay, then recent traffic",
        arguments: peerPathRows
    )
    func peerPathClassification(input: TailnetPeerPathInput, expected: TailnetPeerPath) {
        #expect(classifyPeerPath(input) == expected)
    }

    @Test("A Client node runs only on Personal in the foreground", arguments: clientStartRows)
    func clientNodeStartRule(context: TailnetClientContext, expected: TailnetNodeCommand) {
        #expect(clientNodeCommand(context) == expected)
    }

    static let peerPathRows: [(TailnetPeerPathInput, TailnetPeerPath)] = [
        (
            TailnetPeerPathInput(
                isOnline: false,
                currentAddress: "203.0.113.7:41641",
                peerRelayAddress: nil,
                isActive: true
            ),
            .offline
        ),
        (
            TailnetPeerPathInput(
                isOnline: true,
                currentAddress: "203.0.113.7:41641",
                peerRelayAddress: "198.51.100.2:7777:12",
                isActive: true
            ),
            .direct
        ),
        (
            TailnetPeerPathInput(
                isOnline: true,
                currentAddress: nil,
                peerRelayAddress: "198.51.100.2:7777:12",
                isActive: false
            ),
            .peerRelay
        ),
        (
            TailnetPeerPathInput(isOnline: true, currentAddress: nil, peerRelayAddress: nil, isActive: true),
            .relay
        ),
        (
            TailnetPeerPathInput(isOnline: true, currentAddress: nil, peerRelayAddress: nil, isActive: false),
            .idle
        )
    ]

    static let clientStartRows: [(TailnetClientContext, TailnetNodeCommand)] = [
        (TailnetClientContext(tier: .personal, presence: .foreground), .run),
        (TailnetClientContext(tier: .personal, presence: .background), .stop),
        (TailnetClientContext(tier: .free, presence: .foreground), .stop),
        (TailnetClientContext(tier: .free, presence: .background), .stop)
    ]

    private static let fixedDeviceNames = [
        "",
        " ",
        "\t\n\u{00A0}\u{3000}",
        "📱👩‍💻🇬🇧",
        "\u{0301}\u{0308}\u{0323}",
        "مرحبا שלום \u{202E}",
        String(repeating: "Ünïcødé Mac ", count: 200)
    ]

    private static let deviceNameFragments = [
        "iPhone", "Mac", "Studio", "PRO", "17", "0", "z9", " ", "  ", "\t", "\n", "\u{00A0}", "\u{3000}",
        "-", "--", "_", ".", "’", "'", "(", ")", "📱", "👩‍💻", "🇬🇧", "🏳️‍🌈", "1\u{20E3}",
        "e\u{0301}", "é", "\u{0301}", "a\u{0308}\u{0323}", "İ", "ß", "\u{212A}", "ﬁ", "Ａ", "٣",
        "مرحبا", "שלום", "\u{202E}", "\u{200F}", "東京", "한국", "Ω",
        String(repeating: "x", count: 40), String(repeating: "Ä", count: 30)
    ]

    private static func randomDeviceName(using generator: inout SeededGenerator) -> String {
        let fragmentCount = Int.random(in: 0 ... 40, using: &generator)
        return (0 ..< fragmentCount)
            .map { _ in deviceNameFragments.randomElement(using: &generator) ?? "" }
            .joined()
    }

    private static func isASCIIAlphanumeric(_ character: Character) -> Bool {
        character.isASCII && (character.isLetter || character.isNumber)
    }
}

private struct SeededGenerator: RandomNumberGenerator {
    private var state: UInt64

    init(seed: UInt64) {
        state = seed
    }

    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var mixed = state
        mixed = (mixed ^ (mixed >> 30)) &* 0xBF58_476D_1CE4_E5B9
        mixed = (mixed ^ (mixed >> 27)) &* 0x94D0_49BB_1331_11EB
        return mixed ^ (mixed >> 31)
    }
}
