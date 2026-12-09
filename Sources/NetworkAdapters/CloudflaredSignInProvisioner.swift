import Foundation
import Security
import TransportCore

#if os(macOS)
    public protocol CloudflaredProvisioningProcessHandle: AnyObject, Sendable {
        var outputLines: AsyncStream<String> { get }
        func terminate() async
        func waitUntilExit() async -> Int32
    }

    public protocol CloudflaredProvisioningProcessRunning: Sendable {
        func launch(
            _ request: CloudflaredProcessLaunch
        ) throws(NetworkAdapterError) -> any CloudflaredProvisioningProcessHandle
    }

    public protocol CloudflareProvisioningAPIClient: Sendable {
        func resolveZoneName(zoneID: String, apiToken: String) async throws(NetworkAdapterError) -> String
        func probeAccessAppPermission(accountID: String, apiToken: String) async -> CloudflareAccessAppCheckResult
    }

    public struct CloudflareProvisionedTunnel: Equatable, Sendable {
        public let tunnelID: String
        public let tunnelName: String
        public let hostname: String
        public let zoneName: String
        public let credentials: CloudflareTunnelCredentials
        public let accessCapability: CloudflareAccessAppCheckResult

        public init(
            tunnelID: String,
            tunnelName: String,
            hostname: String,
            zoneName: String,
            credentials: CloudflareTunnelCredentials,
            accessCapability: CloudflareAccessAppCheckResult
        ) {
            self.tunnelID = tunnelID
            self.tunnelName = tunnelName
            self.hostname = hostname
            self.zoneName = zoneName
            self.credentials = credentials
            self.accessCapability = accessCapability
        }
    }

    public protocol CloudflaredSignInProvisioning: Sendable {
        func signInAndProvision(
            preferredSubdomain: CloudflareTunnelName,
            onSignInURL: @escaping @Sendable (URL) async -> Void,
            onPhaseChange: @escaping @Sendable (CloudflareSignInState) async -> Void
        ) async throws(CloudflareSignInFailure) -> CloudflareProvisionedTunnel
    }

    public actor CloudflaredSignInProvisioner: CloudflaredSignInProvisioning {
        private struct StagedContext {
            let binaryURL: URL
            let certURL: URL
            let stagingDir: URL
        }

        private let binaryProvider: any CloudflaredBinaryProviding
        private let processRunner: any CloudflaredProvisioningProcessRunning
        private let apiClient: any CloudflareProvisioningAPIClient
        private let stagingParentDirectory: URL
        private let signInTimeoutSeconds: TimeInterval
        private let commandTimeoutSeconds: TimeInterval

        public init(
            binaryProvider: any CloudflaredBinaryProviding = DefaultCloudflaredBinaryProvider(),
            processRunner: any CloudflaredProvisioningProcessRunning = SystemCloudflaredProvisioningRunner(),
            apiClient: any CloudflareProvisioningAPIClient = URLSessionCloudflareAPIClient(),
            stagingParentDirectory: URL = FileManager.default.temporaryDirectory,
            signInTimeoutSeconds: TimeInterval = 300.0,
            commandTimeoutSeconds: TimeInterval = 30.0
        ) {
            self.binaryProvider = binaryProvider
            self.processRunner = processRunner
            self.apiClient = apiClient
            self.stagingParentDirectory = stagingParentDirectory
            self.signInTimeoutSeconds = max(1.0, signInTimeoutSeconds)
            self.commandTimeoutSeconds = max(1.0, commandTimeoutSeconds)
        }

        public func signInAndProvision(
            preferredSubdomain: CloudflareTunnelName,
            onSignInURL: @escaping @Sendable (URL) async -> Void,
            onPhaseChange: @escaping @Sendable (CloudflareSignInState) async -> Void
        ) async throws(CloudflareSignInFailure) -> CloudflareProvisionedTunnel {
            guard !Task.isCancelled else {
                throw .signInCancelled
            }
            let binaryURL: URL
            do {
                binaryURL = try await binaryProvider.resolveBinaryURL()
            } catch {
                throw .cloudflaredUnavailable
            }
            guard !Task.isCancelled else {
                throw .signInCancelled
            }
            let stagingDir = try createStagingDirectory()
            defer { removeStagingDirectory(stagingDir) }

            await onPhaseChange(.awaitingBrowserSignIn(signInURL: nil))
            try await runBrowserSignIn(
                binaryURL: binaryURL,
                stagingDir: stagingDir,
                onSignInURL: onSignInURL,
                onPhaseChange: onPhaseChange
            )
            await onPhaseChange(.provisioningTunnel)

            let certURL = stagingDir
                .appendingPathComponent(".cloudflared", isDirectory: true)
                .appendingPathComponent("cert.pem")
            let originCert = try loadOriginCert(at: certURL)
            let zoneName = try await resolveZoneName(from: originCert)
            let accessCapability = await apiClient.probeAccessAppPermission(
                accountID: originCert.accountID,
                apiToken: originCert.apiToken
            )
            let staged = StagedContext(binaryURL: binaryURL, certURL: certURL, stagingDir: stagingDir)
            let created = try await createTunnelWithCollisionRetry(
                staged: staged,
                baseName: preferredSubdomain
            )
            guard let subdomainLabel = CloudflareTunnelName(validating: created.tunnelName) else {
                throw .zoneResolutionFailed
            }
            let routedHostname = try await routeDNSWithConflictRetry(
                staged: staged,
                tunnelID: created.credentials.tunnelID,
                baseLabel: subdomainLabel,
                zoneName: zoneName
            )
            return CloudflareProvisionedTunnel(
                tunnelID: created.credentials.tunnelID,
                tunnelName: created.tunnelName,
                hostname: routedHostname.rawValue,
                zoneName: zoneName,
                credentials: created.credentials,
                accessCapability: accessCapability
            )
        }

        private func createStagingDirectory() throws(CloudflareSignInFailure) -> URL {
            let dir = stagingParentDirectory.appendingPathComponent(
                "vetro-cf-signin-\(UUID().uuidString)",
                isDirectory: true
            )
            do {
                try FileManager.default.createDirectory(
                    at: dir,
                    withIntermediateDirectories: true,
                    attributes: [.posixPermissions: 0o700]
                )
            } catch {
                throw .cloudflaredUnavailable
            }
            return dir
        }

        private func removeStagingDirectory(_ dir: URL) {
            try? FileManager.default.removeItem(at: dir)
        }

        private func runBrowserSignIn(
            binaryURL: URL,
            stagingDir: URL,
            onSignInURL: @escaping @Sendable (URL) async -> Void,
            onPhaseChange: @escaping @Sendable (CloudflareSignInState) async -> Void
        ) async throws(CloudflareSignInFailure) {
            guard !Task.isCancelled else {
                throw .signInCancelled
            }
            let launch = CloudflaredProcessLaunch(
                executableURL: binaryURL,
                arguments: ["tunnel", "--no-autoupdate", "login"],
                environment: ["HOME": stagingDir.path]
            )
            let handle: any CloudflaredProvisioningProcessHandle
            do {
                handle = try processRunner.launch(launch)
            } catch {
                throw .cloudflaredUnavailable
            }
            let exitCode: Int32
            do {
                exitCode = try await withTaskCancellationHandler {
                    try await runWithTimeout(seconds: signInTimeoutSeconds) {
                        var reportedURL: URL?
                        for await line in handle.outputLines {
                            if reportedURL == nil, let parsed = extractCloudflaredSignInURL(fromOutputLine: line) {
                                reportedURL = parsed
                                await onSignInURL(parsed)
                                await onPhaseChange(.awaitingBrowserSignIn(signInURL: parsed))
                            }
                        }
                        return await handle.waitUntilExit()
                    }
                } onCancel: {
                    Task { await handle.terminate() }
                }
            } catch NetworkAdapterError.requestTimedOut {
                await handle.terminate()
                throw .signInTimedOut
            } catch {
                await handle.terminate()
                throw Task.isCancelled ? .signInCancelled : .certMissingOrInvalid
            }
            guard !Task.isCancelled else {
                throw .signInCancelled
            }
            guard exitCode == 0 else {
                throw .certMissingOrInvalid
            }
        }

        private func loadOriginCert(at certURL: URL) throws(CloudflareSignInFailure) -> EphemeralCloudflareOriginCert {
            guard let raw = try? String(contentsOf: certURL, encoding: .utf8),
                  case let .success(parsed) = parseOriginCertPEM(raw)
            else {
                throw .certMissingOrInvalid
            }
            return parsed
        }

        private func resolveZoneName(
            from originCert: EphemeralCloudflareOriginCert
        ) async throws(CloudflareSignInFailure) -> String {
            if let der = originCert.originCertificateDER,
               let sanZone = Self.extractZoneFromOriginCertificateDER(der) {
                return sanZone
            }
            do {
                return try await apiClient.resolveZoneName(zoneID: originCert.zoneID, apiToken: originCert.apiToken)
            } catch {
                throw .zoneResolutionFailed
            }
        }

        private func createTunnelWithCollisionRetry(
            staged: StagedContext,
            baseName: CloudflareTunnelName
        ) async throws(CloudflareSignInFailure) -> (tunnelName: String, credentials: CloudflareTunnelCredentials) {
            let suffix = String(UUID().uuidString.replacingOccurrences(of: "-", with: "").prefix(4)).lowercased()
            let candidates = [baseName, baseName.withDisambiguator(suffix)]
            for candidate in candidates {
                let credURL = staged.stagingDir.appendingPathComponent("cred-\(candidate.rawValue).json")
                let result = try await runCommand(
                    binaryURL: staged.binaryURL,
                    arguments: [
                        "tunnel", "--no-autoupdate", "--origincert", staged.certURL.path,
                        "create", "--cred-file", credURL.path, "--output", "json", candidate.rawValue
                    ],
                    environment: ["HOME": staged.stagingDir.path],
                    failureKind: .tunnelCreateFailed
                )
                if result.exitCode == 0,
                   let rawCreds = try? Data(contentsOf: credURL),
                   case let .success(creds) = CloudflareTunnelCredentials.decode(from: rawCreds) {
                    let reportedName = Self.extractCreatedName(from: result.lines) ?? candidate.rawValue
                    return (reportedName, creds)
                }
            }
            throw .tunnelCreateFailed
        }

        private func routeDNSWithConflictRetry(
            staged: StagedContext,
            tunnelID: String,
            baseLabel: CloudflareTunnelName,
            zoneName: String
        ) async throws(CloudflareSignInFailure) -> CloudflareHostname {
            let suffix = String(UUID().uuidString.replacingOccurrences(of: "-", with: "").prefix(4)).lowercased()
            let labels = [baseLabel, baseLabel.withDisambiguator(suffix)]
            var attemptedAny = false
            for label in labels {
                guard let candidate = CloudflareHostname.make(subdomain: label, zone: zoneName) else {
                    continue
                }
                attemptedAny = true
                let result = try await runCommand(
                    binaryURL: staged.binaryURL,
                    arguments: [
                        "tunnel", "--no-autoupdate", "--origincert", staged.certURL.path,
                        "route", "dns", tunnelID, candidate.rawValue
                    ],
                    environment: ["HOME": staged.stagingDir.path],
                    failureKind: .dnsRouteFailed
                )
                if result.exitCode == 0 {
                    return candidate
                }
            }
            throw attemptedAny ? .dnsRouteFailed : .zoneResolutionFailed
        }

        private func runCommand(
            binaryURL: URL,
            arguments: [String],
            environment: [String: String],
            failureKind: CloudflareSignInFailure
        ) async throws(CloudflareSignInFailure) -> (lines: [String], exitCode: Int32) {
            guard !Task.isCancelled else {
                throw .signInCancelled
            }
            let launch = CloudflaredProcessLaunch(
                executableURL: binaryURL,
                arguments: arguments,
                environment: environment
            )
            let handle: any CloudflaredProvisioningProcessHandle
            do {
                handle = try processRunner.launch(launch)
            } catch {
                throw failureKind
            }
            let result: (lines: [String], exitCode: Int32)
            do {
                result = try await withTaskCancellationHandler {
                    try await runWithTimeout(seconds: commandTimeoutSeconds) {
                        var lines: [String] = []
                        for await line in handle.outputLines {
                            lines.append(line)
                        }
                        let exitCode = await handle.waitUntilExit()
                        return (lines, exitCode)
                    }
                } onCancel: {
                    Task { await handle.terminate() }
                }
            } catch {
                await handle.terminate()
                throw Task.isCancelled ? .signInCancelled : failureKind
            }
            guard !Task.isCancelled else {
                throw .signInCancelled
            }
            return result
        }
    }

    extension CloudflaredSignInProvisioner {
        private static func extractCreatedName(from lines: [String]) -> String? {
            for line in lines {
                if case let .success(record) = parseCloudflaredCreateOutput(Data(line.utf8)) {
                    return record.name
                }
            }
            let joined = lines.joined(separator: "\n")
            if case let .success(record) = parseCloudflaredCreateOutput(Data(joined.utf8)) {
                return record.name
            }
            return nil
        }

        static func extractZoneFromOriginCertificateDER(_ der: Data) -> String? {
            guard let cert = SecCertificateCreateWithData(nil, der as CFData) else {
                return nil
            }
            var error: Unmanaged<CFError>?
            guard let values = SecCertificateCopyValues(cert, [kSecOIDSubjectAltName] as CFArray, &error)
                as? [String: Any],
                let sanSection = values[kSecOIDSubjectAltName as String] as? [String: Any],
                let entries = sanSection[kSecPropertyKeyValue as String] as? [[String: Any]]
            else {
                return nil
            }
            let candidates = entries.compactMap { entry -> String? in
                guard let label = entry[kSecPropertyKeyLabel as String] as? String,
                      label == "DNS Name",
                      let value = entry[kSecPropertyKeyValue as String] as? String
                else {
                    return nil
                }
                let stripped = value.hasPrefix("*.") ? String(value.dropFirst(2)) : value
                return CloudflareHostname(validating: stripped)?.rawValue
            }
            return candidates.min(by: { $0.count < $1.count })
        }
    }
#endif
