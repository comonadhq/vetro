import Foundation
import Synchronization

final class DualWebSocketSessionDelegate: NSObject, URLSessionWebSocketDelegate, URLSessionTaskDelegate,
    Sendable {
    private let isQuickTunnel: Bool
    private let statusState = Mutex<(byTaskID: [Int: Int], latest: Int?)>(([:], nil))

    init(isQuickTunnel: Bool) {
        self.isQuickTunnel = isQuickTunnel
    }

    func recordStatus(_ statusCode: Int, forTaskID taskID: Int) {
        statusState.withLock { state in
            if state.byTaskID[taskID] == nil {
                state.byTaskID[taskID] = statusCode
            }
            if state.latest == nil, mapMappableHTTPStatus(statusCode) != nil {
                state.latest = statusCode
            }
        }
    }

    func urlSession(
        _: URLSession,
        task: URLSessionTask,
        willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest _: URLRequest,
        completionHandler: @escaping (URLRequest?) -> Void
    ) {
        recordStatus(response.statusCode, forTaskID: task.taskIdentifier)
        completionHandler(nil)
    }

    func urlSession(_: URLSession, task: URLSessionTask, didCompleteWithError _: (any Error)?) {
        if let http = task.response as? HTTPURLResponse {
            recordStatus(http.statusCode, forTaskID: task.taskIdentifier)
        }
    }

    func mapTransportFailure(for task: URLSessionTask, fallback: NetworkAdapterError) -> NetworkAdapterError {
        let recorded = statusState.withLock { $0.byTaskID[task.taskIdentifier] }
        let responseStatus = (task.response as? HTTPURLResponse)?.statusCode
        if let responseStatus {
            recordStatus(responseStatus, forTaskID: task.taskIdentifier)
        }
        return mapHTTPStatus(recorded ?? responseStatus, fallback: fallback)
    }

    func recordedFailure(fallback: NetworkAdapterError) -> NetworkAdapterError {
        let status = statusState.withLock(\.latest)
        return mapHTTPStatus(status, fallback: fallback)
    }

    private func mapHTTPStatus(_ status: Int?, fallback: NetworkAdapterError) -> NetworkAdapterError {
        guard let status, let mapped = mapMappableHTTPStatus(status) else {
            return fallback
        }
        return mapped
    }

    private func mapMappableHTTPStatus(_ status: Int) -> NetworkAdapterError? {
        switch status {
        case 301, 302, 303, 307, 308:
            .cloudflareAccessUnauthorized("Cloudflare Access web sign-in required")
        case 401:
            .cloudflareAccessUnauthorized("Cloudflare Access rejected missing or expired credentials")
        case 403:
            .cloudflareAccessForbidden("Cloudflare Access policy denied access")
        case 503:
            isQuickTunnel ? .quickTunnelExpired : .connectionFailed("Host Dual-WSS returned HTTP 503")
        default:
            nil
        }
    }
}
