import Foundation
import TransportCore

#if os(macOS)
    public extension CloudflaredSupervisor {
        func startNamedTunnel(
            hostname: String,
            tunnelToken: String,
            startEpoch: UInt64? = nil
        ) async throws(NetworkAdapterError) -> TransportRoute {
            let trimmedToken = tunnelToken.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmedToken.isEmpty else {
                throw .cloudflaredUnavailable("Cloudflare Named Tunnel token is empty")
            }
            let route: TransportRoute
            do {
                route = try TransportRoute.parse("cf://\(hostname.trimmingCharacters(in: .whitespacesAndNewlines))")
            } catch {
                throw .cloudflaredUnavailable("invalid Cloudflare Named Tunnel hostname")
            }
            let (startGeneration, binaryURL) = try await prepareLaunchBinary(startEpoch: startEpoch)
            let launch = CloudflaredProcessLaunch(
                executableURL: binaryURL,
                arguments: ["tunnel", "--no-autoupdate", "run"],
                environment: ["TUNNEL_TOKEN": trimmedToken]
            )
            let handle = try processRunner.launch(launch)
            installRunningNamedHandle(
                handle,
                route: route,
                configDirectory: nil,
                startGeneration: startGeneration,
                startEpoch: startEpoch
            )
            return route
        }

        func startLocallyManagedNamedTunnel(
            hostname: CloudflareHostname,
            credentials: CloudflareTunnelCredentials,
            loopbackPort: UInt16,
            startEpoch: UInt64? = nil
        ) async throws(NetworkAdapterError) -> TransportRoute {
            guard loopbackPort > 0 else {
                throw .cloudflaredUnavailable("loopback Dual-WSS listener port must be bound before Named Tunnel")
            }
            let credentialsJSON: String
            do {
                credentialsJSON = try credentials.encodedJSONString()
            } catch {
                throw .cloudflaredUnavailable("invalid Cloudflare Tunnel credentials")
            }
            let (startGeneration, binaryURL) = try await prepareLaunchBinary(startEpoch: startEpoch)
            let configDir = try writeEphemeralIngressConfig(hostname: hostname, loopbackPort: loopbackPort)
            let configFile = configDir.appendingPathComponent("config.yml")
            let launch = CloudflaredProcessLaunch(
                executableURL: binaryURL,
                arguments: ["tunnel", "--no-autoupdate", "--config", configFile.path, "run", credentials.tunnelID],
                environment: ["TUNNEL_CRED_CONTENTS": credentialsJSON]
            )
            let handle: any CloudflaredProcessHandle
            do {
                handle = try processRunner.launch(launch)
            } catch {
                try? FileManager.default.removeItem(at: configDir)
                throw error
            }
            let route = hostname.transportRoute
            installRunningNamedHandle(
                handle,
                route: route,
                configDirectory: configDir,
                startGeneration: startGeneration,
                startEpoch: startEpoch
            )
            return route
        }
    }

    extension CloudflaredSupervisor {
        private func writeEphemeralIngressConfig(
            hostname: CloudflareHostname,
            loopbackPort: UInt16
        ) throws(NetworkAdapterError) -> URL {
            let dir = FileManager.default.temporaryDirectory
                .appendingPathComponent("vetro-cfd-ingress-\(UUID().uuidString)", isDirectory: true)
            let configFile = dir.appendingPathComponent("config.yml")
            let yaml = renderCloudflaredIngressYAML(hostname: hostname, loopbackPort: loopbackPort)
            do {
                try FileManager.default.createDirectory(
                    at: dir,
                    withIntermediateDirectories: true,
                    attributes: [.posixPermissions: 0o700]
                )
                try Data(yaml.utf8).write(to: configFile, options: .atomic)
            } catch {
                try? FileManager.default.removeItem(at: dir)
                throw .cloudflaredUnavailable("failed to write cloudflared ingress config")
            }
            return dir
        }

        func installRunningNamedHandle(
            _ handle: any CloudflaredProcessHandle,
            route: TransportRoute,
            configDirectory: URL?,
            startGeneration: UInt64,
            startEpoch: UInt64?
        ) {
            activeHandle = handle
            activeHandleGeneration = startGeneration
            activeConfigDirectory = configDirectory
            setRunningNamedState(route: route, generation: startGeneration)
            monitorTask = Task {
                let code = await handle.waitUntilExit()
                await self.handleProcessExit(
                    handle: handle,
                    expectedGeneration: startGeneration,
                    startEpoch: startEpoch,
                    status: code
                )
            }
        }

        public static func parseQuickTunnelRoute(fromLogLine line: String) -> TransportRoute? {
            guard let httpsRange = line.range(of: "https://") else {
                return nil
            }
            let afterScheme = line[httpsRange.upperBound...]
            let hostSlice = afterScheme.prefix { char in
                char.isASCII && (char.isLetter || char.isNumber || char == "-" || char == ".")
            }
            let candidate = String(hostSlice).lowercased()
            guard candidate.hasSuffix(".trycloudflare.com") else {
                return nil
            }
            return try? TransportRoute.parse("cfq://\(candidate)")
        }

        func awaitQuickTunnelRoute(
            from handle: any CloudflaredProcessHandle
        ) async throws(NetworkAdapterError) -> TransportRoute {
            let timeout = quickTunnelStartupTimeoutSeconds
            return try await runWithTimeout(seconds: timeout) {
                for await line in handle.stderrLines {
                    if let route = Self.parseQuickTunnelRoute(fromLogLine: line) {
                        return route
                    }
                }
                throw NetworkAdapterError.cloudflaredUnavailable(
                    "cloudflared exited before publishing a Quick Tunnel URL"
                )
            }
        }

        private enum ObserverBucket: CaseIterable {
            case waiters, completed
        }

        func recordTerminationWaiterJoined() {
            activeTerminationWaiters += 1
            resumeObservers(&terminationWaiterObservers, reaching: activeTerminationWaiters)
        }

        func recordTerminationCompleted() {
            completedTerminationCount += 1
            resumeObservers(&completedTerminationObservers, reaching: completedTerminationCount)
        }

        func waitForTerminationWaiterCountForTesting(_ count: Int) async -> Bool {
            await waitForObserverCount(count, in: .waiters)
        }

        func waitForCompletedTerminationCountForTesting(_ count: Int) async -> Bool {
            await waitForObserverCount(count, in: .completed)
        }

        var terminationObserverCountForTesting: Int {
            terminationWaiterObservers.count
        }

        private func currentCount(for bucket: ObserverBucket) -> Int {
            switch bucket {
            case .waiters: activeTerminationWaiters
            case .completed: completedTerminationCount
            }
        }

        private func appendObserver(_ observer: TerminationWaiterObserver, to bucket: ObserverBucket) {
            switch bucket {
            case .waiters: terminationWaiterObservers.append(observer)
            case .completed: completedTerminationObservers.append(observer)
            }
        }

        private func resumeObservers(_ observers: inout [TerminationWaiterObserver], reaching count: Int) {
            var ready: [CheckedContinuation<Bool, Never>] = []
            observers.removeAll { observer in
                if observer.minCount <= count {
                    ready.append(observer.continuation)
                    return true
                }
                return false
            }
            for continuation in ready {
                continuation.resume(returning: true)
            }
        }

        private func waitForObserverCount(_ count: Int, in bucket: ObserverBucket) async -> Bool {
            if currentCount(for: bucket) >= count { return true }
            if Task.isCancelled { return false }
            let observerID = UUID()
            return await withTaskCancellationHandler {
                await withCheckedContinuation { continuation in
                    if currentCount(for: bucket) >= count {
                        continuation.resume(returning: true)
                    } else if Task.isCancelled {
                        continuation.resume(returning: false)
                    } else {
                        appendObserver(
                            TerminationWaiterObserver(id: observerID, minCount: count, continuation: continuation),
                            to: bucket
                        )
                    }
                }
            } onCancel: {
                Task { await self.cancelObserver(id: observerID) }
            }
        }

        private func cancelObserver(id: UUID) {
            if let index = terminationWaiterObservers.firstIndex(where: { $0.id == id }) {
                terminationWaiterObservers.remove(at: index).continuation.resume(returning: false)
            } else if let index = completedTerminationObservers.firstIndex(where: { $0.id == id }) {
                completedTerminationObservers.remove(at: index).continuation.resume(returning: false)
            }
        }
    }
#endif
