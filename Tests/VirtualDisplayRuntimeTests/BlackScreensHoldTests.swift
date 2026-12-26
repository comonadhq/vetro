#if os(macOS)
    import Foundation
    import Testing
    @testable import VirtualDisplayRuntime

    @Suite("Black Screens: The Pipe to the Helper", .serialized, .timeLimit(.minutes(1)))
    struct BlackScreensHoldTests {
        @Test("The helper gets one byte, and only after show [control:black-hold-show]")
        func helperGetsOneByte() async throws {
            let mark = MarkFile()
            let hold = try #require(await shell("""
            echo ready; head -c 1 > \(mark.path).part; mv \(mark.path).part \(mark.path); cat > /dev/null
            """).start(leavingOut: nil))
            defer { hold.end() }
            let textBefore = mark.text

            #expect(hold.show())
            try await waitFor { mark.text != nil }

            #expect(textBefore == nil)
            #expect(mark.text == "+")
        }

        @Test("The helper gets the Vetro Display as an argument and as a line [control:black-hold-vetro-display]")
        func helperGetsTheVetroDisplay() async throws {
            let mark = MarkFile()
            let helper = HelperBlackScreens(
                executableURL: URL(filePath: "/bin/sh"),
                arguments: { displayID in
                    ["-c", "echo ready; read line; echo \(displayID ?? 0)$line > \(mark.path)"]
                }
            )
            let hold = try #require(await helper.start(leavingOut: 900))
            hold.leaveOut(901)
            await hold.waitUntilGone()

            #expect(mark.text == "900-901\n")
        }

        @Test("The end closes the pipe, and then the helper ends [control:black-hold-end]")
        func endClosesThePipe() async throws {
            let mark = MarkFile()
            let hold = try #require(await shell("echo ready; cat > /dev/null; echo end > \(mark.path)")
                .start(leavingOut: nil))
            let textBefore = mark.text
            hold.end()
            hold.end()
            await hold.waitUntilGone()

            #expect(textBefore == nil)
            #expect(mark.text == "end\n")
            #expect(!hold.show())
        }

        @Test("macOS ends a helper that does not hear the end [control:black-hold-kill]")
        func deafHelperEndsToo() async throws {
            let hold = try #require(await shell("echo ready; exec sleep 300", endLimit: .milliseconds(100))
                .start(leavingOut: nil))
            hold.end()
            await hold.waitUntilGone()

            #expect(kill(hold.processID, 0) == -1)
        }

        @Test("A helper that says nothing, ends or is missing gives no hold [control:black-hold-no-start]")
        func noReadyLineGivesNoHold() async throws {
            let mark = MarkFile()
            let silent = shell("cat > /dev/null; echo end > \(mark.path)", startLimit: .milliseconds(200))
            #expect(await silent.start(leavingOut: nil) == nil)
            try await waitFor { mark.text == "end\n" }
            #expect(await shell("exit 1").start(leavingOut: nil) == nil)
            #expect(await HelperBlackScreens(executableURL: URL(filePath: "/none")).start(leavingOut: nil) == nil)
        }

        @Test("An order to a dead helper gives false and does not end the Mac app [control:black-hold-dead]")
        func orderToADeadHelperIsSafe() async throws {
            let hold = try #require(await shell("echo ready").start(leavingOut: nil))
            await hold.waitUntilGone()
            hold.leaveOut(901)

            #expect(!hold.show())
        }

        private func shell(
            _ script: String,
            startLimit: Duration = .seconds(20),
            endLimit: Duration = .seconds(20)
        ) -> HelperBlackScreens {
            HelperBlackScreens(
                executableURL: URL(filePath: "/bin/sh"),
                arguments: { _ in ["-c", script] },
                startLimit: startLimit,
                endLimit: endLimit
            )
        }

        private func waitFor(_ condition: () -> Bool) async throws {
            let deadline = ContinuousClock.now + .seconds(20)
            while ContinuousClock.now < deadline, !condition() {
                try await Task.sleep(for: .milliseconds(10))
            }
            #expect(condition())
        }
    }

    private final class MarkFile: Sendable {
        let path = FileManager.default.temporaryDirectory.appending(path: "vetro-black-\(UUID().uuidString)").path

        var text: String? {
            try? String(contentsOfFile: path, encoding: .utf8)
        }

        deinit {
            try? FileManager.default.removeItem(atPath: path)
        }
    }
#endif
