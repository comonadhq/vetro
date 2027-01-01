#if os(macOS)
    import Foundation
    import Testing
    @testable import VirtualDisplayRuntime

    @Suite("Only This Display: The Helper Keeps or Returns the Layout")
    @MainActor
    struct OnlyThisDisplayRuleTests {
        struct Row: Sendable, CustomTestStringConvertible {
            let testDescription: String
            let start: [MacScreen]
            var change: @Sendable (FakeMacScreens.Mac) -> Void = { _ in }
            var laterChange: (@Sendable (FakeMacScreens.Mac) -> Void)?
            let requests: [[UInt32]]
            let isOnAtTheEnd: Bool
        }

        @Test("Each Mac screen follows one time, and a person at the Mac wins [control:only-display-rule]", arguments: [
            Row(testDescription: "one screen", start: [.vetro, .mac(1)], requests: [[1]], isOnAtTheEnd: true),
            Row(
                testDescription: "two screens",
                start: [.mac(2), .vetro, .mac(1)],
                requests: [[1, 2]],
                isOnAtTheEnd: true
            ),
            Row(testDescription: "no screen", start: [.vetro], requests: [], isOnAtTheEnd: true),
            Row(
                testDescription: "an old mirror of the owner",
                start: [.vetro, .mac(1), .mac(2, mirrors: 1)],
                requests: [[1, 2]],
                isOnAtTheEnd: true
            ),
            Row(
                testDescription: "a new screen",
                start: [.vetro, .mac(1)],
                change: { $0.screens.append(.mac(3)) },
                requests: [[1], [3]],
                isOnAtTheEnd: true
            ),
            Row(
                testDescription: "a screen goes away",
                start: [.vetro, .mac(1), .mac(2)],
                change: { $0.screens.removeAll { $0.id == 2 } },
                requests: [[1, 2]],
                isOnAtTheEnd: true
            ),
            Row(
                testDescription: "a new size ends the mirror",
                start: [.vetro, .mac(1)],
                change: { $0.screens = [.vetro(width: 800), .mac(1)] },
                requests: [[1], [1]],
                isOnAtTheEnd: true
            ),
            Row(
                testDescription: "a new size in two steps, and the mirror ends first",
                start: [.vetro, .mac(1)],
                change: {
                    $0.comingReads = [[.vetro, .mac(1)]]
                    $0.screens = [.vetro(width: 800), .mac(1)]
                },
                requests: [[1], [1]],
                isOnAtTheEnd: true
            ),
            Row(
                testDescription: "a screen goes away and comes back",
                start: [.vetro, .mac(1), .mac(2)],
                change: { $0.screens.removeAll { $0.id == 2 } },
                laterChange: { $0.screens.append(.mac(2)) },
                requests: [[1, 2], [2]],
                isOnAtTheEnd: true
            ),
            Row(
                testDescription: "a person ends the mirror",
                start: [.vetro, .mac(1)],
                change: { $0.screens = [.vetro, .mac(1)] },
                requests: [[1]],
                isOnAtTheEnd: false
            ),
            Row(
                testDescription: "a new size keeps the mirror, and then a person ends it",
                start: [.vetro, .mac(1)],
                change: { $0.screens = [.vetro(width: 800), .mac(1, mirrors: 900)] },
                laterChange: { $0.screens = [.vetro(width: 800), .mac(1)] },
                requests: [[1]],
                isOnAtTheEnd: false
            ),
            Row(
                testDescription: "the Vetro Display goes away",
                start: [.vetro, .mac(1)],
                change: { $0.screens = [.mac(1)] },
                requests: [[1]],
                isOnAtTheEnd: false
            ),
            Row(
                testDescription: "the Vetro Display mirrors a Mac screen",
                start: [.vetro, .mac(1)],
                change: { $0.screens = [.mac(900, mirrors: 1), .mac(1)] },
                requests: [[1]],
                isOnAtTheEnd: false
            )
        ])
        func helperFollowsTheScreens(row: Row) {
            let mac = FakeMacScreens.Mac(row.start)
            let helper = helper(on: mac)

            let isOnAfterTheStart = run(helper, steps: 8)
            row.change(mac)
            var isOnAtTheEnd = run(helper, steps: 8)
            if let laterChange = row.laterChange {
                laterChange(mac)
                isOnAtTheEnd = isOnAtTheEnd && run(helper, steps: 8)
            }
            helper.end()
            helper.end()

            #expect(isOnAfterTheStart)
            #expect(isOnAtTheEnd == row.isOnAtTheEnd)
            #expect(mac.requests == row.requests)
            #expect(mac.readyCount == 1)
            #expect(mac.returnCount == 1)
        }

        @Test("The end of the pipe gives the layout back at once [control:only-display-kill]", .timeLimit(.minutes(1)))
        func endOfThePipeReturnsTheLayout() async throws {
            let mac = FakeMacScreens.Mac([.vetro, .mac(1)])
            let helper = helper(on: mac)
            #expect(run(helper, steps: 8))
            #expect(mac.readyCount == 1)
            let pipe = Pipe()
            let readsBefore = mac.readCount
            let watch = Task { await helper.watch(pipe.fileHandleForReading.fileDescriptor) }
            while mac.readCount == readsBefore {
                await Task.yield()
            }
            let returnsBefore = mac.returnCount

            let closedAt = ContinuousClock.now
            try pipe.fileHandleForWriting.close()
            while mac.returnCount == 0, ContinuousClock.now - closedAt < .seconds(5) {
                try await Task.sleep(for: .milliseconds(5))
            }
            let (returnsAfter, took) = (mac.returnCount, ContinuousClock.now - closedAt)
            helper.end()
            await watch.value

            #expect(returnsBefore == 0)
            #expect(returnsAfter == 1)
            #expect(mac.returnCount == 1)
            #expect(took < .milliseconds(200))
        }

        @Test("A refused mirror ends with no ready line and gives the layout back [control:only-display-refused]")
        func refusedMirrorEnds() {
            let mac = FakeMacScreens.Mac([.vetro, .mac(1)])
            mac.isRefusing = true
            let helper = helper(on: mac)

            #expect(!run(helper, steps: 8))
            helper.end()
            #expect(mac.readyCount == 0)
            #expect(mac.returnCount == 1)
        }

        @Test("In 300 random days, ready never comes while a screen is apart [control:only-display-random]")
        func randomDaysKeepTheRules() {
            for seed in 1 ... 300 {
                var random = SeededRandom(seed: UInt64(seed))
                var rule = OnlyThisDisplayRule(displayID: 900)
                var screens = [MacScreen.vetro, .mac(1)]
                var askedAtThisSize: [UInt32: Int] = [:]
                var gone: [UInt32] = []
                for _ in 0 ..< 120 {
                    if Int.random(in: 0 ..< 4, using: &random) == 0 {
                        change(&screens, gone: &gone, askedAtThisSize: &askedAtThisSize, using: &random)
                    }
                    switch rule.next(screens) {
                    case .ready:
                        #expect(screens.dropFirst().allSatisfy { $0.mirrors == 900 }, "seed \(seed)")
                    case let .mirror(apart):
                        for screen in apart {
                            askedAtThisSize[screen, default: 0] += 1
                            #expect(askedAtThisSize[screen] == 1, "seed \(seed)")
                        }
                        if Bool.random(using: &random) {
                            screens = screens.map { apart.contains($0.id) ? .mac($0.id, mirrors: 900) : $0 }
                        }
                    case .wait, .end:
                        break
                    }
                }
            }
        }

        private func change(
            _ screens: inout [MacScreen],
            gone: inout [UInt32],
            askedAtThisSize: inout [UInt32: Int],
            using random: inout SeededRandom
        ) {
            switch Int.random(in: 0 ..< 5, using: &random) {
            case 0:
                screens = [.vetro(width: Int.random(in: 600 ... 9000, using: &random))] + screens.dropFirst()
                askedAtThisSize = [:]
            case 1 where screens.count < 4:
                let next = UInt32.random(in: 10 ... 100_000, using: &random)
                screens.append(.mac(next))
            case 2 where screens.count > 1:
                let away = screens.remove(at: Int.random(in: 1 ..< screens.count, using: &random)).id
                askedAtThisSize[away] = nil
                gone.append(away)
            case 3 where !gone.isEmpty:
                screens.append(.mac(gone.removeLast()))
            default:
                screens = [screens[0]] + screens.dropFirst().map { .mac($0.id) }
            }
        }

        private func helper(on mac: FakeMacScreens.Mac) -> OnlyThisDisplayHelper {
            OnlyThisDisplayHelper(displayID: 900, screens: FakeMacScreens(mac: mac)) { mac.readyCount += 1 }
        }

        private func run(_ helper: OnlyThisDisplayHelper, steps: Int) -> Bool {
            (0 ..< steps).allSatisfy { _ in helper.tick() }
        }
    }

    struct FakeMacScreens: MacScreens {
        final class Mac: @unchecked Sendable {
            var screens: [MacScreen]
            var comingReads: [[MacScreen]] = []
            var requests: [[UInt32]] = []
            var isRefusing = false
            var readCount = 0
            var readyCount = 0
            var returnCount = 0

            init(_ screens: [MacScreen]) {
                self.screens = screens
            }
        }

        let mac: Mac

        func read() -> [MacScreen]? {
            mac.readCount += 1
            return mac.comingReads.isEmpty ? mac.screens : mac.comingReads.removeFirst()
        }

        func mirror(_ screens: [UInt32], of displayID: UInt32) -> Bool {
            mac.requests.append(screens)
            guard !mac.isRefusing else {
                return false
            }
            mac.screens = mac.screens.map { screens.contains($0.id) ? .mac($0.id, mirrors: displayID) : $0 }
            return true
        }

        func returnToOldLayout() {
            mac.returnCount += 1
        }
    }

    struct SeededRandom: RandomNumberGenerator {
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

    extension MacScreen {
        static let vetro = vetro(width: 1200)

        static func vetro(width: Int) -> MacScreen {
            MacScreen(id: 900, mirrors: nil, width: width, height: 2600)
        }

        static func mac(_ id: UInt32, mirrors: UInt32? = nil) -> MacScreen {
            MacScreen(id: id, mirrors: mirrors, width: 1728, height: 1117)
        }
    }
#endif
