#if os(macOS)
    import CapturePipeline
    import CoreProtocol
    import Foundation
    import VirtualDisplayRuntime

    enum StandInCommand: Equatable {
        case create
        case turnOn
        case resize(width: UInt32, height: UInt32)
        case turnOff
        case quit

        init?(line: String) {
            let words = line.split(separator: " ").map(String.init)
            switch words.first {
            case "create": self = .create
            case "on": self = .turnOn
            case "off": self = .turnOff
            case "quit": self = .quit
            case "size":
                guard words.count == 3, let width = UInt32(words[1]), let height = UInt32(words[2]) else {
                    return nil
                }
                self = .resize(width: width, height: height)
            default: return nil
            }
        }

        var line: String {
            switch self {
            case .create: "create"
            case .turnOn: "on"
            case let .resize(width, height): "size \(width) \(height)"
            case .turnOff: "off"
            case .quit: "quit"
            }
        }
    }

    struct StandInHost {
        static let doneLine = "done"
        static let failedLine = "failed"
        private static let lifetime: Duration = .seconds(60)
        private static let firstSize = (width: UInt32(1200), height: UInt32(2600))

        private let ownerID = UUID()
        private let driver: OnlyThisDisplayDriver
        private let manager: VetroDisplayManager

        init(programURL: URL) {
            driver = OnlyThisDisplayDriver(screens: HelperMacScreensHold(executableURL: programURL))
            manager = VetroDisplayManager(driver: driver, serialStore: TimeSerialStore())
        }

        func run() async -> Never {
            Task {
                try? await Task.sleep(for: Self.lifetime)
                exit(EXIT_FAILURE)
            }
            do {
                for try await line in FileHandle.standardInput.bytes.lines {
                    guard let command = StandInCommand(line: line) else {
                        exit(EXIT_FAILURE)
                    }
                    await print(obey(command) ? Self.doneLine : Self.failedLine)
                    fflush(stdout)
                }
            } catch {
                exit(EXIT_FAILURE)
            }
            exit(EXIT_SUCCESS)
        }

        private func obey(_ command: StandInCommand) async -> Bool {
            switch command {
            case .create:
                return await configure(width: Self.firstSize.width, height: Self.firstSize.height)
            case let .resize(width, height):
                return await configure(width: width, height: height)
            case .turnOn:
                guard let displayID = await manager.activeVirtualDisplayID(for: ownerID) else {
                    return false
                }
                return await driver.turnOn(displayID: displayID) {}
            case .turnOff:
                await driver.turnOff()
                return true
            case .quit:
                _ = await manager.releaseAll()
                exit(EXIT_SUCCESS)
            }
        }

        private func configure(width: UInt32, height: UInt32) async -> Bool {
            guard let viewport = try? ViewportPixels(width: width, height: height) else {
                return false
            }
            let request = VirtualDisplayRequest(viewport: viewport, aspect: .viewport)
            _ = await manager.configure(ownerID: ownerID, request: request)
            return await manager.activeVirtualDisplayID(for: ownerID) != nil
        }
    }

    private struct TimeSerialStore: VirtualDisplaySerialStoring {
        func reserveNextSerial() throws(VirtualDisplaySerialError) -> UInt32 {
            UInt32(clamping: Int64(Date().timeIntervalSince1970))
        }
    }
#endif
