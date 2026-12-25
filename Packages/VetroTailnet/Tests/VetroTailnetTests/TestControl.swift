import CryptoKit
import Foundation
import NetworkAdapters
@_spi(Testing) import TailnetLive
import TransportCore

struct TestControlFailure: Error, CustomStringConvertible {
    let description: String
}

final class TestControl {
    static let tailnetName = "fake-control.example.net"
    static let magicDNSSuffix = "tail-scale.ts.net"
    static let homeRelayRegion = "test"

    private static let executable = Task { try await buildExecutable() }

    let url: URL
    private let input: Pipe
    private let exited: AsyncStream<Void>

    private init(url: URL, input: Pipe, exited: AsyncStream<Void>) {
        self.url = url
        self.input = input
        self.exited = exited
    }

    static func start(keyExpiryHost: String, keyExpiry: Date, requiringSignIn: Bool) async throws -> TestControl {
        let process = Process()
        process.executableURL = try await executable.value
        process.arguments = [
            "-key-expiry-host", keyExpiryHost,
            "-key-expiry", keyExpiry.formatted(.iso8601),
            "-require-auth=\(requiringSignIn)"
        ]
        let input = Pipe()
        let output = Pipe()
        process.standardInput = input
        process.standardOutput = output
        let (exited, markExited) = AsyncStream<Void>.makeStream()
        process.terminationHandler = { _ in markExited.finish() }
        try process.run()
        for try await line in output.fileHandleForReading.bytes.lines {
            let reply = try JSONDecoder().decode(ControlReply.self, from: Data(line.utf8))
            return TestControl(url: reply.controlURL, input: input, exited: exited)
        }
        throw TestControlFailure(description: "the test control closed its output before it printed its URL")
    }

    private static func buildExecutable() async throws -> URL {
        let packageRoot = URL(filePath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let binary = packageRoot.appending(path: ".build/vetro-testcontrol")
        let build = Process()
        build.executableURL = URL(filePath: "/usr/bin/env")
        build.arguments = [
            "go", "-C", packageRoot.appending(path: "go").path(percentEncoded: false),
            "build", "-buildvcs=false", "-o", binary.path(percentEncoded: false), "./cmd/vetro-testcontrol"
        ]
        let (exited, markExited) = AsyncStream<Void>.makeStream()
        build.terminationHandler = { _ in markExited.finish() }
        try build.run()
        for await _ in exited {}
        guard build.terminationStatus == 0 else {
            throw TestControlFailure(
                description: "go build of the test control gave exit code \(build.terminationStatus)"
            )
        }
        return binary
    }

    func completeSignIn(_ signInURL: URL) async throws {
        let approved = try checkSignInApprovalURL(signInURL.absoluteString).get()
        var request = URLRequest(url: url.appending(path: approved.url.path()))
        request.httpMethod = "POST"
        let (_, response) = try await URLSession.shared.data(for: request)
        guard (response as? HTTPURLResponse)?.statusCode == 200 else {
            throw TestControlFailure(description: "the test control refused the sign-in at \(signInURL): \(response)")
        }
    }

    func close() async throws {
        try input.fileHandleForWriting.close()
        for await _ in exited {}
    }
}

private struct ControlReply: Decodable {
    let controlURL: URL
}

struct TailnetPair {
    static let hostName = "macbook-pro-vetro"
    static let clientName = "iphone-17-pro-vetro"
    static let hostKeyExpiry = Date(timeIntervalSince1970: 4_102_444_800)

    let host: LiveTailnetNodeDriver
    let hostConfiguration: TailnetNodeConfiguration
    let client: LiveTailnetNodeDriver
    let hostSelf: TailnetSelf
}

func withTestControl(
    requiringSignIn: Bool = false,
    keyExpiryHost: String = TailnetPair.hostName,
    keyExpiry: Date = TailnetPair.hostKeyExpiry,
    _ body: (TestControl, URL) async throws -> Void
) async throws {
    let control = try await TestControl.start(
        keyExpiryHost: keyExpiryHost,
        keyExpiry: keyExpiry,
        requiringSignIn: requiringSignIn
    )
    let stateRoot = FileManager.default.temporaryDirectory.appending(path: "vetro-tailnet-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: stateRoot, withIntermediateDirectories: false)
    var failure: (any Error)?
    do {
        try await body(control, stateRoot)
    } catch {
        failure = error
    }
    try await control.close()
    try FileManager.default.removeItem(at: stateRoot)
    if let failure {
        throw failure
    }
}

func withTailnetPair(_ body: (TailnetPair) async throws -> Void) async throws {
    try await withTestControl { control, stateRoot in
        let host = LiveTailnetNodeDriver(controlURL: control.url)
        let client = LiveTailnetNodeDriver(controlURL: control.url)
        var failure: (any Error)?
        do {
            let hostConfiguration = try nodeConfiguration(TailnetPair.hostName, stateRoot: stateRoot)
            try await host.start(hostConfiguration)
            let hostSelf = try await awaitRunning(host)
            try await client.start(nodeConfiguration(TailnetPair.clientName, stateRoot: stateRoot))
            _ = try await awaitRunning(client)
            _ = try await awaitStatus(of: client) { status in
                status.peers.contains { $0.stableNodeID == hostSelf.stableNodeID }
            }
            try await body(TailnetPair(
                host: host,
                hostConfiguration: hostConfiguration,
                client: client,
                hostSelf: hostSelf
            ))
        } catch {
            failure = error
        }
        await client.stop()
        await host.stop()
        if let failure {
            throw failure
        }
    }
}

func awaitStatus(
    of driver: LiveTailnetNodeDriver,
    until reached: (TailnetNodeStatus) -> Bool
) async throws -> TailnetNodeStatus {
    let deadline = ContinuousClock.now + .seconds(30)
    while true {
        let status = try await driver.status()
        if reached(status) {
            return status
        }
        guard ContinuousClock.now < deadline else {
            throw TestControlFailure(description: "the node status never reached the wanted state: \(status)")
        }
        try await Task.sleep(for: .milliseconds(50))
    }
}

func awaitRunning(_ driver: LiveTailnetNodeDriver) async throws -> TailnetSelf {
    let status = try await awaitStatus(of: driver) { status in
        status.backendState == .running && status.selfNode?.addresses.isEmpty == false
    }
    guard let selfNode = status.selfNode else {
        throw TestControlFailure(description: "a running node has no self identity: \(status)")
    }
    return selfNode
}

let freshStateKey: TailnetStateKeyRenewal = { SymmetricKey(size: .bits256) }

func nodeConfiguration(_ name: String, stateRoot: URL) throws -> TailnetNodeConfiguration {
    try TailnetNodeConfiguration(
        nodeName: TailnetNodeName(validating: name),
        stateDirectory: stateRoot.appending(path: name),
        stateKey: SymmetricKey(size: .bits256)
    )
}
