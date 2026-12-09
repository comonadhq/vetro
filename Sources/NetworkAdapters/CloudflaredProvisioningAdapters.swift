import Foundation
import Synchronization
import TransportCore

#if os(macOS)
    public final class SystemCloudflaredProvisioningHandle: CloudflaredProvisioningProcessHandle {
        public let outputLines: AsyncStream<String>
        private let continuation: AsyncStream<String>.Continuation
        private let process: Process
        private let outputPipe: Pipe
        private let terminated = Mutex<Bool>(false)

        init(process: Process, outputPipe: Pipe) {
            self.process = process
            self.outputPipe = outputPipe
            let (stream, cont) = AsyncStream<String>.makeStream(bufferingPolicy: .bufferingNewest(256))
            outputLines = stream
            continuation = cont
            let buffer = Mutex<String>("")
            outputPipe.fileHandleForReading.readabilityHandler = { handle in
                let data = handle.availableData
                if data.isEmpty {
                    handle.readabilityHandler = nil
                    let tail = buffer.withLock { current -> String in
                        let value = current
                        current = ""
                        return value
                    }
                    if !tail.isEmpty {
                        cont.yield(tail)
                    }
                    cont.finish()
                    return
                }
                guard let chunk = String(data: data, encoding: .utf8) else {
                    return
                }
                let lines = buffer.withLock { current -> [String] in
                    current.append(chunk)
                    var ready: [String] = []
                    while let newline = current.firstIndex(of: "\n") {
                        ready.append(String(current[..<newline]))
                        current.removeSubrange(...newline)
                    }
                    if current.utf8.count > 16384 {
                        current = String(current.suffix(16384))
                    }
                    return ready
                }
                for line in lines {
                    cont.yield(line)
                }
            }
        }

        public func terminate() async {
            let shouldStop = terminated.withLock { done -> Bool in
                if done {
                    return false
                }
                done = true
                return true
            }
            guard shouldStop else {
                return
            }
            outputPipe.fileHandleForReading.readabilityHandler = nil
            continuation.finish()
            if process.isRunning {
                process.terminate()
            }
        }

        public func waitUntilExit() async -> Int32 {
            await withCheckedContinuation { cont in
                if !process.isRunning {
                    cont.resume(returning: process.terminationStatus)
                    return
                }
                process.terminationHandler = { finished in
                    cont.resume(returning: finished.terminationStatus)
                }
            }
        }
    }

    public struct SystemCloudflaredProvisioningRunner: CloudflaredProvisioningProcessRunning {
        public init() {}

        public func launch(
            _ request: CloudflaredProcessLaunch
        ) throws(NetworkAdapterError) -> any CloudflaredProvisioningProcessHandle {
            let process = Process()
            let outputPipe = Pipe()
            process.executableURL = request.executableURL
            process.arguments = request.arguments
            process.environment = ProcessInfo.processInfo.environment.merging(request.environment) { _, new in new }
            process.standardOutput = outputPipe
            process.standardError = outputPipe
            do {
                try process.run()
            } catch {
                throw .cloudflaredUnavailable("failed to start cloudflared: \(error.localizedDescription)")
            }
            return SystemCloudflaredProvisioningHandle(process: process, outputPipe: outputPipe)
        }
    }

    public struct URLSessionCloudflareAPIClient: CloudflareProvisioningAPIClient {
        private static let apiBase = "https://api.cloudflare.com/client/v4"
        private let timeoutSeconds: TimeInterval

        public init(timeoutSeconds: TimeInterval = 15.0) {
            self.timeoutSeconds = max(2.0, timeoutSeconds)
        }

        public func resolveZoneName(zoneID: String, apiToken: String) async throws(NetworkAdapterError) -> String {
            guard let encodedZone = zoneID.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed),
                  let url = URL(string: "\(Self.apiBase)/zones/\(encodedZone)")
            else {
                throw .connectionFailed("invalid Cloudflare zone identifier")
            }
            let (data, status) = try await performGET(url: url, apiToken: apiToken)
            guard status == 200,
                  let decoded = try? JSONDecoder().decode(CloudflareZoneResponse.self, from: data),
                  decoded.success,
                  let name = decoded.result?.name.trimmingCharacters(in: .whitespacesAndNewlines),
                  !name.isEmpty
            else {
                throw .connectionFailed("Cloudflare zone lookup failed (HTTP \(status))")
            }
            return name.lowercased()
        }

        public func probeAccessAppPermission(
            accountID: String,
            apiToken: String
        ) async -> CloudflareAccessAppCheckResult {
            guard let encodedAccount = accountID.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed),
                  let url = URL(string: "\(Self.apiBase)/accounts/\(encodedAccount)/access/apps?per_page=1")
            else {
                return .manualDashboardSetupRequired(httpStatus: 0, apiCode: nil)
            }
            do {
                let (data, status) = try await performGET(url: url, apiToken: apiToken)
                return Self.interpretAccessAppsProbeResponse(status: status, data: data)
            } catch {
                return .manualDashboardSetupRequired(httpStatus: 0, apiCode: nil)
            }
        }

        static func interpretAccessAppsProbeResponse(
            status: Int,
            data: Data
        ) -> CloudflareAccessAppCheckResult {
            guard let decoded = try? JSONDecoder().decode(CloudflareAPIEnvelope.self, from: data) else {
                return .manualDashboardSetupRequired(httpStatus: status, apiCode: nil)
            }
            if status == 200, decoded.success {
                return .canListAccessApps
            }
            return .manualDashboardSetupRequired(httpStatus: status, apiCode: decoded.errors?.first?.code)
        }

        private func performGET(url: URL, apiToken: String) async throws(NetworkAdapterError) -> (Data, Int) {
            var request = URLRequest(url: url)
            request.httpMethod = "GET"
            request.timeoutInterval = timeoutSeconds
            request.cachePolicy = .reloadIgnoringLocalCacheData
            request.setValue("Bearer \(apiToken)", forHTTPHeaderField: "Authorization")
            request.setValue("application/json", forHTTPHeaderField: "Accept")
            let data: Data
            let response: URLResponse
            do {
                (data, response) = try await URLSession.shared.data(for: request)
            } catch {
                throw .connectionFailed("Cloudflare API request failed: \(error.localizedDescription)")
            }
            guard let http = response as? HTTPURLResponse else {
                throw .connectionFailed("Cloudflare API returned a non-HTTP response")
            }
            return (data, http.statusCode)
        }
    }

    private struct CloudflareZoneResponse: Decodable {
        struct ZoneResult: Decodable {
            let name: String
        }

        let success: Bool
        let result: ZoneResult?
    }

    private struct CloudflareAPIEnvelope: Decodable {
        struct APIError: Decodable {
            let code: Int
        }

        let success: Bool
        let errors: [APIError]?
    }
#endif
