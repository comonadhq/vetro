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
            #expect(SystemCloudflaredProcessHandle.terminationGrace == .milliseconds(500))
            let runner = SystemCloudflaredProvisioningRunner(grace: .milliseconds(50))
            let handle = try runner.launch(CloudflaredProcessLaunch(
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
            { /usr/bin/env; echo "mode $(/usr/bin/stat -f %Lp "$HOME")"; echo "arguments $*"; } > "$HOME/../../seen.txt"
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
                processRunner: SystemCloudflaredProvisioningRunner(grace: .milliseconds(50)),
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
            try await Task.sleep(for: .milliseconds(40))
            #expect(try FileManager.default.contentsOfDirectory(atPath: staging.path).isEmpty)

            let seen = try String(contentsOf: root.appendingPathComponent("seen.txt"), encoding: .utf8)
                .split(separator: "\n").map(String.init)
            #expect(seen.contains("PATH=/usr/bin:/bin"))
            #expect(seen.contains("mode 700"))
            #expect(seen.contains("arguments tunnel --no-autoupdate --config /dev/null login"))
            #expect(seen.contains { $0.hasPrefix("HOME=\(staging.path)/vetro-cf-signin-") })
            #expect(!seen.contains { $0.hasPrefix("USER=") })
        }

        @Test(
            "Each secret file of a sign-in gets mode 0600, also after another mode [control:cfd-secret-mode]",
            arguments: ["644", "000"]
        )
        func secretFilesGetTheModeOfTheHost(mode: String) async throws {
            let root = try makeTempStagingRoot(prefix: "vetro-cfd-mode")
            defer { try? FileManager.default.removeItem(at: root) }
            let provisioner = try CloudflaredSignInProvisioner(
                binaryProvider: ScriptBinaryProvider(url: makeSecretWriter(in: root, mode: mode)),
                apiClient: FakeCloudflareAPIClient(
                    zoneNameResult: .success("example.com"),
                    accessProbeResult: .manualDashboardSetupRequired(httpStatus: 403, apiCode: nil)
                ),
                stagingParentDirectory: root.appendingPathComponent("staging", isDirectory: true)
            )
            _ = try await provisioner.signInAndProvision(
                preferredSubdomain: #require(CloudflareTunnelName(validating: "studio-mac")),
                onSignInURL: { _ in },
                onPhaseChange: { _ in }
            )

            let modes = try String(contentsOf: root.appendingPathComponent("modes.txt"), encoding: .utf8)
            #expect(modes == "cert 600\ncert 600\ncred 600\n")
        }

        private func makeSecretWriter(in root: URL, mode: String) throws -> URL {
            let pem = makeFakeOriginCertPEM(zoneID: "zone-1", accountID: "acct-1", apiToken: "token-1")
            try Data(pem.utf8).write(to: root.appendingPathComponent("cert.txt"))
            let credentials = [
                "AccountTag": "acct-1",
                "TunnelSecret": Data(repeating: 0x33, count: 32).base64EncodedString(),
                "TunnelID": "11111111-2222-3333-4444-555555555555"
            ]
            try JSONEncoder().encode(credentials).write(to: root.appendingPathComponent("cred.txt"))
            let script = root.appendingPathComponent("cloudflared")
            try Data("""
            #!/bin/sh
            root="$HOME/../.."
            cert="$HOME/.cloudflared/cert.pem"
            case "$7" in
            create)
              /usr/bin/stat -f "cert %Lp" "$cert" >> "$root/modes.txt"
              /bin/cp "$root/cred.txt" "$9" && /bin/chmod \(mode) "$9" ;;
            route)
              /usr/bin/stat -f "cert %Lp" "$cert" >> "$root/modes.txt"
              /usr/bin/stat -f "cred %Lp" "$HOME"/cred-*.json >> "$root/modes.txt" ;;
            *)
              /bin/mkdir -p "$HOME/.cloudflared"
              /bin/cp "$root/cert.txt" "$cert" && /bin/chmod \(mode) "$cert" ;;
            esac
            """.utf8).write(to: script)
            try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: script.path)
            return script
        }

        @Test("The start of the app removes only abandoned sign-in folders [control:cfd-stale-folders]")
        func startRemovesOnlyAbandonedSignInFolders() async throws {
            let root = try makeTempStagingRoot(prefix: "vetro-cfd-sweep")
            defer { try? FileManager.default.removeItem(at: root) }
            let files = FileManager.default
            func folder(_ name: String) throws -> URL {
                let url = root.appendingPathComponent(name, isDirectory: true)
                try files.createDirectory(at: url, withIntermediateDirectories: true)
                try Data("secret".utf8).write(to: url.appendingPathComponent("cert.pem"))
                return url
            }
            let abandoned = try folder("vetro-cf-signin-\(UUID().uuidString)")
            let otherName = try folder("vetro-cf-signin-notes")
            let otherPrefix = try folder("other-\(UUID().uuidString)")
            let link = root.appendingPathComponent("vetro-cf-signin-\(UUID().uuidString)")
            try files.createSymbolicLink(at: link, withDestinationURL: otherPrefix)

            let running = BlockingLoginHandle()
            let provisioner = makeTestProvisioner(
                runner: BlockingLoginRunner(handle: running),
                apiClient: FakeCloudflareAPIClient(
                    zoneNameResult: .success("example.com"),
                    accessProbeResult: .manualDashboardSetupRequired(httpStatus: 403, apiCode: 9109)
                ),
                stagingRoot: root
            )
            let name = try #require(CloudflareTunnelName(validating: "studio-mac"))
            let before = try Set(files.contentsOfDirectory(atPath: root.path))
            let signIn = Task {
                try await provisioner.signInAndProvision(
                    preferredSubdomain: name,
                    onSignInURL: { _ in },
                    onPhaseChange: { _ in }
                )
            }
            await running.waitUntilLaunched()
            let live = try #require(Set(files.contentsOfDirectory(atPath: root.path)).subtracting(before).first)

            CloudflaredSignInProvisioner.removeStaleStagingDirectories(in: root)
            let left = try Set(files.contentsOfDirectory(atPath: root.path))
            #expect(left == [otherName, otherPrefix, link].reduce(into: [live]) { $0.insert($1.lastPathComponent) })
            #expect(!left.contains(abandoned.lastPathComponent))
            #expect(files.fileExists(atPath: otherPrefix.appendingPathComponent("cert.pem").path))
            signIn.cancel()
            _ = try? await signIn.value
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
