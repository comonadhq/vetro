import Foundation
import TransportCore

#if os(macOS)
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
