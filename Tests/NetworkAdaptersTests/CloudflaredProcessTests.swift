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

        @Test("The end of cloudflared waits for its exit, also when it ignores the signal [control:cfd-exit-wait]")
        func terminateWaitsForTheExit() async throws {
            let handle = try SystemCloudflaredProvisioningRunner().launch(CloudflaredProcessLaunch(
                executableURL: URL(fileURLWithPath: "/bin/sh"),
                arguments: ["-c", "trap '' TERM; echo $$; while :; do sleep 0.05; done"],
                environment: [:]
            ))
            let firstLine = await handle.outputLines.first { _ in true }
            let processID = try #require(firstLine.flatMap { pid_t($0) })
            async let first: Void = handle.terminate()
            async let second: Void = handle.terminate()
            _ = await (first, second)
            #expect(kill(processID, 0) == -1)
            #expect(await handle.waitUntilExit() == SIGKILL)
            #expect(await handle.waitUntilExit() == SIGKILL)
        }

        @Test("A cancelled sign-in leaves no secret file [control:cfd-cancel-leaves-nothing]")
        func cancelledSignInLeavesNoSecretFile() async throws {
            let root = try makeTempStagingRoot(prefix: "vetro-cfd-cancel")
            defer { try? FileManager.default.removeItem(at: root) }
            let script = root.appendingPathComponent("cloudflared")
            try Data("""
            #!/bin/zsh -f
            zmodload -F zsh/files b:zf_mkdir
            zmodload zsh/zselect
            trap '' TERM
            { /usr/bin/env; echo "mode $(/usr/bin/stat -f %Lp "$HOME")"; } > "$HOME/../../seen.txt"
            echo "https://dash.cloudflare.com/argotunnel?callback=https%3A%2F%2Flogin.cloudflareaccess.org%2Fx"
            while :; do
              zf_mkdir -p "$HOME/.cloudflared"
              echo secret > "$HOME/.cloudflared/cert.pem"
              zselect -t 1
            done
            """.utf8).write(to: script)
            try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: script.path)
            let staging = root.appendingPathComponent("staging", isDirectory: true)
            let provisioner = CloudflaredSignInProvisioner(
                binaryProvider: ScriptBinaryProvider(url: script),
                stagingParentDirectory: staging
            )
            let (signInURLs, urlContinuation) = AsyncStream<URL>.makeStream()
            let name = try #require(CloudflareTunnelName(validating: "studio-mac"))
            let signIn = Task {
                try await provisioner.signInAndProvision(
                    preferredSubdomain: name,
                    onSignInURL: { urlContinuation.yield($0) },
                    onPhaseChange: { _ in }
                )
            }
            _ = await signInURLs.first { _ in true }
            signIn.cancel()
            await #expect(throws: CloudflareSignInFailure.signInCancelled) { _ = try await signIn.value }
            try await Task.sleep(for: .milliseconds(100))
            #expect(try FileManager.default.contentsOfDirectory(atPath: staging.path).isEmpty)

            let seen = try String(contentsOf: root.appendingPathComponent("seen.txt"), encoding: .utf8)
                .split(separator: "\n").map(String.init)
            #expect(seen.contains("PATH=/usr/bin:/bin"))
            #expect(seen.contains("mode 700"))
            #expect(seen.contains { $0.hasPrefix("HOME=\(staging.path)/vetro-cf-signin-") })
            #expect(!seen.contains { $0.hasPrefix("USER=") })
        }

        private func lines(of stream: AsyncStream<String>) async -> [String] {
            await stream.reduce(into: []) { $0.append($1) }
        }
    }

    private struct ScriptBinaryProvider: CloudflaredBinaryProviding {
        let url: URL

        func resolveBinaryURL() async throws(NetworkAdapterError) -> URL {
            url
        }
    }
#endif
