import Foundation
import Testing
import TransportCore
@testable import NetworkAdapters

#if os(macOS)
    @Suite("cloudflared process", .timeLimit(.minutes(1)))
    struct CloudflaredProcessTests {
        @Test("cloudflared gets only the variables of its launch [control:cfd-exact-environment]")
        func cloudflaredGetsOnlyTheVariablesOfItsLaunch() async throws {
            let signIn = try SystemCloudflaredProvisioningRunner().launch(CloudflaredProcessLaunch(
                executableURL: URL(fileURLWithPath: "/usr/bin/env"),
                arguments: [],
                environment: ["VETRO_TEST": "value"]
            ))
            #expect(await lines(of: signIn.outputLines) == ["VETRO_TEST=value"])

            let tunnel = try SystemCloudflaredProcessRunner().launch(CloudflaredProcessLaunch(
                executableURL: URL(fileURLWithPath: "/bin/sh"),
                arguments: ["-c", "/usr/bin/env >&2"],
                environment: [:]
            ))
            let names = await lines(of: tunnel.stderrLines).compactMap { $0.split(separator: "=").first }
            #expect(names.contains("PWD"))
            #expect(!names.contains("HOME"))
            #expect(!names.contains("USER"))
        }

        private func lines(of stream: AsyncStream<String>) async -> [String] {
            await stream.reduce(into: []) { $0.append($1) }
        }
    }
#endif
