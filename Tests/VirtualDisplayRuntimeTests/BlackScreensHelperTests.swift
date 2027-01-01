#if os(macOS)
    import CoreGraphics
    import Foundation
    import Synchronization
    import Testing
    @testable import VirtualDisplayRuntime

    @Suite("Black Screens: The Helper Covers the Screens", .timeLimit(.minutes(1)))
    @MainActor
    struct BlackScreensHelperTests {
        @Test("The windows stay invisible until the Mac app says show [control:black-helper-order]")
        func windowsWaitForTheMacApp() {
            let mac = FakeBlackWindows([.mac(1), .mac(2)])
            let helper = helper(on: mac)

            helper.start()
            let atReady = mac.coversAtReady
            helper.take(BlackScreensOrders.leaveOut(900))
            let beforeShow = mac.covers.map(\.isVisible)
            helper.take(BlackScreensOrders.show)

            #expect(atReady == [Cover(displayIDs: [1, 2], isVisible: false)])
            #expect(beforeShow == [false, false])
            #expect(mac.covers.last == Cover(displayIDs: [1, 2], isVisible: true))
        }

        @Test("A new screen, a new size and a lost screen change the windows [control:black-helper-screens]")
        func windowsFollowTheScreens() {
            let mac = FakeBlackWindows([.mac(1)])
            let helper = helper(on: mac)
            helper.start()
            helper.take(BlackScreensOrders.show)

            mac.change([.mac(1), .mac(2)])
            mac.change([.mac(1, width: 800), .mac(2)])
            let widths = mac.lastFrames.map(\.width)
            mac.change([.mac(2)])
            mac.change([])

            #expect(widths == [800, 1728])
            #expect(mac.covers.suffix(4).map(\.displayIDs) == [[1, 2], [1, 2], [2], []])
            #expect(mac.covers.suffix(4).map(\.isVisible) == [true, true, true, true])
        }

        @Test("The Vetro Display stays free from the start and after a line [control:black-helper-vetro-display]")
        func vetroDisplayStaysFree() {
            let mac = FakeBlackWindows([.mac(1), .mac(900), .mac(901)])
            let helper = helper(on: mac, leavingOut: 900)
            helper.start()
            helper.take(BlackScreensOrders.leaveOut(901))
            helper.take(BlackScreensOrders.leaveOut(nil))

            #expect(mac.covers.map(\.displayIDs) == [[1, 901], [1, 900], [1, 900, 901]])
        }

        @Test("With Only This Display, the mirrored Mac screens are black too [control:black-helper-mirror]")
        func mirroredScreensAreBlack() {
            let mac = FakeBlackWindows([.mac(1), .mac(900)])
            let helper = helper(on: mac, leavingOut: 900)
            helper.start()
            helper.take(BlackScreensOrders.show)
            mac.change([.mac(900, isMirrored: true)])
            mac.change([.mac(1), .mac(900)])

            #expect(mac.covers.suffix(3).map(\.displayIDs) == [[1], [900], [1]])
            #expect(mac.covers.suffix(3).map(\.isVisible) == [true, true, true])
        }

        @Test("An order can come in parts, and noise changes nothing [control:black-helper-orders]")
        func ordersComeInParts() {
            var orders = BlackScreensOrders()
            let first = orders.take(Data("-9".utf8))
            let second = orders.take(Data("01\n+x\n-0\n-?\n-7\n".utf8))
            #expect(first.isEmpty)
            #expect(second == [.leaveOut(901), .show, .leaveOut(nil), .leaveOut(7)])
            #expect(BlackScreensOrders.show.count == 1)
        }

        @Test("The end of the pipe ends the helper one time, after its orders [control:black-helper-pipe]")
        func endOfThePipeEndsTheHelper() async throws {
            let pipe = Pipe()
            let log = Mutex<[String]>([])
            BlackScreensHelper.follow(
                pipe.fileHandleForReading,
                onEnd: { log.withLock { $0.append("end") } },
                onOrders: { bytes in log.withLock { $0.append(String(bytes: bytes, encoding: .utf8) ?? "") } }
            )
            try pipe.fileHandleForWriting.write(contentsOf: BlackScreensOrders.show)
            try await waitForLog(log) { $0 == ["+"] }
            try pipe.fileHandleForWriting.close()
            try await waitForLog(log) { $0 == ["+", "end"] }
        }

        @Test("The closed pipe ends the helper also while its main thread hangs [control:black-helper-hang]")
        func closedPipeEndsAHelperThatHangs() throws {
            let (pipe, end) = (Pipe(), DispatchSemaphore(value: 0))
            BlackScreensHelper.follow(
                pipe.fileHandleForReading,
                onEnd: { end.signal() },
                onOrders: { _ in BlackScreensHelper.onTheRunLoop {} }
            )
            try pipe.fileHandleForWriting.write(contentsOf: BlackScreensOrders.show)
            try pipe.fileHandleForWriting.close()
            #expect(Thread.isMainThread && end.wait(timeout: .now() + 20) == .success)
        }

        @Test("The end of the Mac app ends the helper, also with an open pipe [control:black-helper-mac-app]")
        func endOfTheMacAppEndsTheHelper() throws {
            let (macApp, end) = (Process(), DispatchSemaphore(value: 0))
            macApp.executableURL = URL(filePath: "/bin/sleep")
            macApp.arguments = ["300"]
            try macApp.run()
            let watch = BlackScreensHelper.followEnd(of: macApp.processIdentifier) { end.signal() }
            defer { watch.cancel() }
            let isEarly = end.wait(timeout: .now() + .milliseconds(200)) == .success
            kill(macApp.processIdentifier, SIGKILL)
            #expect(!isEarly && end.wait(timeout: .now() + 20) == .success)

            let limit = ContinuousClock.now + .seconds(20)
            while kill(macApp.processIdentifier, 0) == 0, ContinuousClock.now < limit { usleep(5000) }
            let late = BlackScreensHelper.followEnd(of: macApp.processIdentifier) { end.signal() }
            defer { late.cancel() }
            #expect(end.wait(timeout: .now() + 20) == .success)
        }

        @Test("The main queue still works while the app loop of the helper runs [control:black-helper-queue]")
        func mainQueueWorksInTheLoop() async {
            let didWork = await withCheckedContinuation { answer in
                BlackScreensHelper.onTheRunLoop {
                    let isDone = Mutex(false)
                    DispatchQueue.main.async { isDone.withLock { $0 = true } }
                    let deadline = ContinuousClock.now + .seconds(20)
                    while !isDone.withLock({ $0 }), ContinuousClock.now < deadline {
                        CFRunLoopRunInMode(.defaultMode, 0.05, true)
                    }
                    answer.resume(returning: isDone.withLock { $0 })
                }
            }
            #expect(didWork)
        }

        @Test("Only its own two words start the helper [control:black-helper-words]")
        func onlyItsWordsStartTheHelper() {
            #expect(BlackScreensHelper.arguments(leavingOut: 901) == ["black-screens", "901"])
            #expect(BlackScreensHelper.arguments(leavingOut: nil) == ["black-screens", "0"])
            let rows: [([String], Bool)] = [
                (["VetroKeeper", "black-screens", "901"], true),
                (["VetroKeeper", "black-screens", "0"], true),
                (["VetroKeeper", "black-screens"], false),
                (["VetroKeeper", "black-screens", "one"], false),
                (["VetroKeeper", "only-this-display", "901"], false),
                (["VetroKeeper"], false)
            ]
            for (words, isStart) in rows {
                #expect((BlackScreensHelper(arguments: words) != nil) == isStart, "\(words)")
            }
        }

        private func helper(on mac: FakeBlackWindows, leavingOut displayID: UInt32? = nil) -> BlackScreensHelper {
            BlackScreensHelper(leavingOut: displayID, windows: mac) { mac.coversAtReady = mac.covers }
        }

        private func waitForLog(_ log: borrowing Mutex<[String]>, _ isDone: ([String]) -> Bool) async throws {
            let deadline = ContinuousClock.now + .seconds(20)
            while ContinuousClock.now < deadline, !isDone(log.withLock { $0 }) {
                try await Task.sleep(for: .milliseconds(5))
            }
            #expect(isDone(log.withLock { $0 }))
        }
    }

    private struct Cover: Equatable {
        let displayIDs: [UInt32]
        let isVisible: Bool
    }

    @MainActor
    private final class FakeBlackWindows: BlackWindows {
        private(set) var covers: [Cover] = []
        private(set) var lastFrames: [CGRect] = []
        var coversAtReady: [Cover] = []
        private var current: [MacScreenArea]
        private var onChange: (@MainActor () -> Void)?

        init(_ screens: [MacScreenArea]) {
            current = screens
        }

        func change(_ screens: [MacScreenArea]) {
            current = screens
            onChange?()
        }

        func screens() -> [MacScreenArea] {
            current
        }

        func cover(_ screens: [MacScreenArea], isVisible: Bool) {
            covers.append(Cover(displayIDs: screens.map(\.displayID), isVisible: isVisible))
            lastFrames = screens.map(\.frame)
        }

        func followScreens(_ onChange: @escaping @MainActor () -> Void) {
            self.onChange = onChange
        }
    }

    private extension MacScreenArea {
        static func mac(_ displayID: UInt32, width: CGFloat = 1728, isMirrored: Bool = false) -> MacScreenArea {
            MacScreenArea(
                displayID: displayID,
                frame: CGRect(x: 0, y: 0, width: width, height: 1117),
                isMirrored: isMirrored
            )
        }
    }
#endif
