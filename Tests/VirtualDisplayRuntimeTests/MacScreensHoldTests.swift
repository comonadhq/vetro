#if os(macOS)
    import Foundation
    import Synchronization
    import Testing
    @testable import VirtualDisplayRuntime

    @Suite("Only This Display: The Pipe to the Helper", .serialized, .timeLimit(.minutes(1)))
    struct MacScreensHoldTests {
        @Test("The helper gives the layout back when the pipe closes [control:only-display-pipe]")
        func closedPipeEndsTheHelper() async throws {
            let mark = Mark()
            let hold = shell("echo on; cat > /dev/null; touch \(mark.path)")
            let ends = Mutex(0)

            #expect(await hold.hold(on: 901) { ends.withLock { $0 += 1 } })
            let child = Process()
            child.executableURL = URL(filePath: "/bin/sleep")
            child.arguments = ["20"]
            try child.run()
            defer { child.terminate() }
            let existsBefore = mark.exists
            await hold.letGo(of: 901)

            #expect(!existsBefore)
            try await waitFor { mark.exists }
            #expect(ends.withLock { $0 } == 0)
        }

        @Test("A helper that says nothing, ends or is missing gives no hold [control:only-display-no-start]")
        func noReadyLineGivesNoHold() async throws {
            let mark = Mark()
            let silent = shell("cat > /dev/null; touch \(mark.path)", startLimit: .milliseconds(50))
            #expect(await !silent.hold(on: 901) {})
            try await waitFor { mark.exists }
            #expect(await !shell("exit 1").hold(on: 901) {})
            #expect(await !HelperMacScreensHold(executableURL: URL(filePath: "/none")).hold(on: 901) {})
        }

        @Test("A helper that ends by itself tells the Mac app one time [control:only-display-self-end]")
        func helperThatEndsTellsTheApp() async throws {
            let ends = Mutex(0)
            let hold = shell("echo on; sleep 0.1")

            #expect(await hold.hold(on: 901) { ends.withLock { $0 += 1 } })
            try await waitFor { ends.withLock { $0 } == 1 }
            await hold.letGo(of: 901)

            #expect(ends.withLock { $0 } == 1)
        }

        @Test("A slow return holds the Mac app only for the limit, and it still ends [control:only-display-slow]")
        func slowReturnStillEnds() async throws {
            let usual = HelperMacScreensHold(executableURL: URL(filePath: "/bin/sh"))
            #expect(await usual.returnLimit == .milliseconds(300))
            let (go, mark) = (Mark(), Mark())
            let hold = shell(
                "echo on; cat > /dev/null; while [ ! -e \(go.path) ]; do sleep 0.01; done; touch \(mark.path)",
                returnLimit: .milliseconds(50)
            )
            #expect(await hold.hold(on: 901) {})

            await hold.letGo(of: 901)

            #expect(!mark.exists)
            #expect(FileManager.default.createFile(atPath: go.path, contents: nil))
            try await waitFor { mark.exists }
        }

        private func shell(
            _ script: String,
            startLimit: Duration = .seconds(5),
            returnLimit: Duration = .milliseconds(300)
        ) -> HelperMacScreensHold {
            HelperMacScreensHold(
                executableURL: URL(filePath: "/bin/sh"),
                arguments: { _ in ["-c", script] },
                startLimit: startLimit,
                returnLimit: returnLimit
            )
        }

        private func waitFor(_ condition: () -> Bool) async throws {
            let deadline = ContinuousClock.now + .seconds(5)
            while ContinuousClock.now < deadline, !condition() {
                try await Task.sleep(for: .milliseconds(10))
            }
            #expect(condition())
        }
    }

    private final class Mark: Sendable {
        let path = FileManager.default.temporaryDirectory.appending(path: "vetro-only-\(UUID().uuidString)").path

        var exists: Bool {
            FileManager.default.fileExists(atPath: path)
        }

        deinit {
            try? FileManager.default.removeItem(atPath: path)
        }
    }
#endif
