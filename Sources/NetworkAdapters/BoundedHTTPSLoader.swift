import Foundation

struct BoundedHTTPSLoader: Sendable {
    enum Redirects: Sendable {
        case refuse
        case followHTTPS
    }

    enum LoadError: Error {
        case tooLarge
    }

    let redirects: Redirects
    let maxBytes: Int
    let idleSeconds: TimeInterval
    let totalSeconds: TimeInterval
    var configure: @Sendable (URLSessionConfiguration) -> Void = { _ in }

    func data(for request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        let configuration = ClientDualWebSocketTransport.makeURLSessionConfiguration(
            timeoutSeconds: idleSeconds,
            isLoopback: false
        )
        configuration.timeoutIntervalForResource = totalSeconds
        configure(configuration)
        let session = URLSession(configuration: configuration)
        defer { session.invalidateAndCancel() }
        var request = request
        request.timeoutInterval = idleSeconds
        let (bytes, response) = try await session.bytes(for: request, delegate: RedirectRule(redirects: redirects))
        guard let http = response as? HTTPURLResponse else {
            throw URLError(.badServerResponse)
        }
        var body: [UInt8] = []
        for try await byte in bytes {
            guard body.count < maxBytes else {
                throw LoadError.tooLarge
            }
            body.append(byte)
        }
        return (Data(body), http)
    }
}

private final class RedirectRule: NSObject, URLSessionTaskDelegate {
    private let redirects: BoundedHTTPSLoader.Redirects

    init(redirects: BoundedHTTPSLoader.Redirects) {
        self.redirects = redirects
    }

    func urlSession(
        _: URLSession,
        task _: URLSessionTask,
        willPerformHTTPRedirection _: HTTPURLResponse,
        newRequest request: URLRequest
    ) async -> URLRequest? {
        switch redirects {
        case .refuse:
            nil
        case .followHTTPS:
            request.url?.scheme?.lowercased() == "https" ? request : nil
        }
    }
}
