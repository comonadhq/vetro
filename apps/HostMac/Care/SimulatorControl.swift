import Foundation
import Security

private struct SimulatorListing: Decodable {
    struct Device: Decodable {
        let udid: UUID
        let name: String
        let state: String
        let lastBootedAt: Date?
        let lastUsedAt: Date?
    }

    let devices: [String: [Device]]
}

private struct ProgramLaunch {
    private let process = Process()
    private let pipe = Pipe()

    init(_ program: URL, arguments: [String]) {
        process.executableURL = program
        process.arguments = arguments
        process.environment = ["HOME": NSHomeDirectory(), "PATH": "/usr/bin:/bin"]
        process.standardOutput = pipe
        process.standardError = FileHandle.nullDevice
        process.standardInput = FileHandle.nullDevice
    }

    func start() -> Bool {
        (try? process.run()) != nil
    }

    func output(within limit: DispatchTimeInterval) -> (status: Int32, data: Data) {
        let guardTimer = DispatchSource.makeTimerSource(queue: .global(qos: .utility))
        guardTimer.schedule(deadline: .now() + limit)
        guardTimer.setEventHandler { [process] in process.terminate() }
        guardTimer.resume()
        defer { guardTimer.cancel() }
        let data = (try? pipe.fileHandleForReading.readToEnd()) ?? Data()
        process.waitUntilExit()
        return (process.terminationStatus, data)
    }
}

struct SimulatorControl: Sendable {
    static let systemProgram = URL(
        fileURLWithPath: "/Library/Developer/PrivateFrameworks/CoreSimulator.framework"
            + "/Versions/A/Resources/bin/simctl"
    )

    var program = Self.systemProgram
    var timeLimit: DispatchTimeInterval = .seconds(30)
    var isTrusted: @Sendable (URL) -> Bool = Self.isSignedByApple

    func list() -> [CleanupSimulator]? {
        guard let output = run(["list", "devices", "-j"]), output.status == 0 else {
            return nil
        }
        return Self.simulators(from: output.data)
    }

    func delete(_ id: UUID, inStep: CareStepGate) -> SimulatorDeletion {
        guard let launch = makeLaunch(["delete", id.uuidString]) else {
            return .failed
        }
        var didStart = false
        guard inStep({ didStart = launch.start() }) else {
            return .notAllowed
        }
        guard didStart, launch.output(within: timeLimit).status == 0, let remaining = list() else {
            return .failed
        }
        return remaining.contains { $0.id == id } ? .failed : .deleted
    }

    static func simulators(from data: Data) -> [CleanupSimulator]? {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        guard let listing = try? decoder.decode(SimulatorListing.self, from: data) else {
            return nil
        }
        return listing.devices.flatMap { runtime, devices in
            devices.map { device in
                CleanupSimulator(
                    id: device.udid,
                    name: [device.name, systemName(of: runtime)].compactMap(\.self).joined(separator: ", "),
                    isShutDown: device.state == "Shutdown",
                    lastUse: device.lastBootedAt ?? device.lastUsedAt
                )
            }
        }
    }

    static func systemName(of runtime: String) -> String? {
        guard let parts = runtime.split(separator: ".").last?.split(separator: "-"), parts.count > 1 else {
            return nil
        }
        return "\(parts[0]) \(parts.dropFirst().joined(separator: "."))"
    }

    private func run(_ arguments: [String]) -> (status: Int32, data: Data)? {
        guard let launch = makeLaunch(arguments), launch.start() else {
            return nil
        }
        return launch.output(within: timeLimit)
    }

    private func makeLaunch(_ arguments: [String]) -> ProgramLaunch? {
        isTrusted(program) ? ProgramLaunch(program, arguments: arguments) : nil
    }

    private static func isSignedByApple(_ program: URL) -> Bool {
        let rule = "identifier \"com.apple.CoreSimulator.simctl\" and anchor apple"
        var code: SecStaticCode?
        var requirement: SecRequirement?
        guard SecStaticCodeCreateWithPath(program as CFURL, [], &code) == errSecSuccess, let code,
              SecRequirementCreateWithString(rule as CFString, [], &requirement) == errSecSuccess, let requirement
        else {
            return false
        }
        let flags = SecCSFlags(rawValue: kSecCSStrictValidate)
        return SecStaticCodeCheckValidity(code, flags, requirement) == errSecSuccess
    }
}
