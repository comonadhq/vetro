#if os(macOS)
    import Foundation
    import Network
    import Synchronization
    import TransportCore

    public struct SystemTailscaleLocalAPIClient: TailnetPeerVerifier, TailnetSelfStatusSource {
        private let endpointsProvider: @Sendable () -> [TailscaleLocalAPIEndpoint]
        private let timeoutSeconds: TimeInterval

        public init(
            searchDirectories: [URL]? = nil,
            unixSocketPaths: [String]? = nil,
            timeoutSeconds: TimeInterval = 3.0
        ) {
            let dirs = searchDirectories
            let sockets = unixSocketPaths
            endpointsProvider = {
                TailscaleLocalAPIDiscovery.discoverEndpoints(
                    searchDirectories: dirs ?? TailscaleLocalAPIDiscovery.defaultMacOSSearchDirectories(),
                    unixSocketPaths: sockets ?? TailscaleLocalAPIDiscovery.defaultUnixSocketPaths()
                )
            }
            self.timeoutSeconds = max(0.2, timeoutSeconds)
        }

        public init(
            endpointProvider: @escaping @Sendable () -> TailscaleLocalAPIEndpoint?,
            timeoutSeconds: TimeInterval = 3.0
        ) {
            endpointsProvider = {
                if let endpoint = endpointProvider() {
                    return [endpoint]
                }
                return []
            }
            self.timeoutSeconds = max(0.2, timeoutSeconds)
        }

        public func fetchSelfStatus() async throws(NetworkAdapterError) -> TailscaleSelfStatus {
            let endpoints = try requireEndpoints()
            var lastError: NetworkAdapterError = .tailscaleLocalAPIUnavailable(
                "Tailscale LocalAPI endpoint was not found"
            )
            for endpoint in endpoints {
                do throws(NetworkAdapterError) {
                    switch endpoint {
                    case let .loopbackHTTP(port, token):
                        let client = LoopbackTailscaleLocalAPIClient(
                            port: port,
                            token: token,
                            timeoutSeconds: timeoutSeconds
                        )
                        return try await client.fetchSelfStatus()
                    case let .unixSocket(path):
                        let data = try await sendUnixSocketGET(path: path, pathAndQuery: "/localapi/v0/status")
                        return try TailscaleLocalAPIParser.parseStatusResponse(data)
                    }
                } catch {
                    lastError = error
                }
            }
            throw lastError
        }

        public func whois(remoteAddress: String) async throws(NetworkAdapterError) -> TailscalePeerIdentity {
            let endpoints = try requireEndpoints()
            let normalized = TailscaleAddressClassifier.normalizeIPAddress(remoteAddress)
            guard !normalized.isEmpty,
                  let encoded = normalized.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed)
            else {
                throw .tailscalePeerDenied("invalid remote address")
            }
            var lastError: NetworkAdapterError = .tailscaleLocalAPIUnavailable(
                "Tailscale LocalAPI endpoint was not found"
            )
            for endpoint in endpoints {
                do throws(NetworkAdapterError) {
                    switch endpoint {
                    case let .loopbackHTTP(port, token):
                        let client = LoopbackTailscaleLocalAPIClient(
                            port: port,
                            token: token,
                            timeoutSeconds: timeoutSeconds
                        )
                        return try await client.whois(remoteAddress: normalized)
                    case let .unixSocket(path):
                        let data = try await sendUnixSocketGET(
                            path: path,
                            pathAndQuery: "/localapi/v0/whois?addr=\(encoded)"
                        )
                        return try TailscaleLocalAPIParser.parseWhoisResponse(data)
                    }
                } catch {
                    lastError = error
                }
            }
            throw lastError
        }

        private func requireEndpoints() throws(NetworkAdapterError) -> [TailscaleLocalAPIEndpoint] {
            let endpoints = endpointsProvider()
            guard !endpoints.isEmpty else {
                throw .tailscaleLocalAPIUnavailable("Tailscale LocalAPI endpoint was not found")
            }
            return endpoints
        }

        private func sendUnixSocketGET(
            path: String,
            pathAndQuery: String
        ) async throws(NetworkAdapterError) -> Data {
            let timeout = timeoutSeconds
            return try await runWithTimeout(seconds: timeout) {
                try await performUnixSocketGET(path: path, pathAndQuery: pathAndQuery)
            }
        }
    }

    private func performUnixSocketGET(
        path: String,
        pathAndQuery: String
    ) async throws(NetworkAdapterError) -> Data {
        let queue = DispatchQueue(label: "uk.co.comonad.vetro.tailscale.unix")
        let parameters = NWParameters.tcp
        let connection = NWConnection(to: .unix(path: path), using: parameters)
        defer { connection.cancel() }

        try await waitUntilConnectionReady(connection, queue: queue)
        let requestText = "GET \(pathAndQuery) HTTP/1.1\r\n"
            + "Host: local-tailscaled.sock\r\n"
            + "Sec-Tailscale: localapi\r\n"
            + "Connection: close\r\n\r\n"
        try await sendAll(Data(requestText.utf8), over: connection)
        let rawResponse = try await receiveAll(
            over: connection,
            maxBytes: TailscaleLocalAPIParser.maxResponseBytes + 16384
        )
        return try parseHTTPResponseBody(rawResponse)
    }

    private func sendAll(_ data: Data, over connection: NWConnection) async throws(NetworkAdapterError) {
        do {
            try await withTaskCancellationHandler {
                try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
                    let resumed = Mutex(false)
                    connection.send(content: data, completion: .contentProcessed { error in
                        let first = resumed.withLock { done -> Bool in
                            guard !done else {
                                return false
                            }
                            done = true
                            return true
                        }
                        guard first else {
                            return
                        }
                        if let error {
                            continuation
                                .resume(throwing: NetworkAdapterError
                                    .tailscaleLocalAPIUnavailable(error.localizedDescription))
                        } else {
                            continuation.resume()
                        }
                    })
                }
            } onCancel: {
                connection.cancel()
            }
        } catch let adapterError as NetworkAdapterError {
            throw adapterError
        } catch {
            throw .tailscaleLocalAPIUnavailable(error.localizedDescription)
        }
    }

    private func receiveAll(over connection: NWConnection, maxBytes: Int) async throws(NetworkAdapterError) -> Data {
        var accumulated = Data()
        while accumulated.count <= maxBytes {
            let chunk = try await receiveNextChunk(over: connection)
            if chunk.isEmpty {
                return accumulated
            }
            accumulated.append(chunk)
        }
        throw .tailscaleLocalAPIUnavailable("LocalAPI Unix socket response exceeded limit")
    }

    private func receiveNextChunk(over connection: NWConnection) async throws(NetworkAdapterError) -> Data {
        do {
            return try await withTaskCancellationHandler {
                try await withCheckedThrowingContinuation { continuation in
                    let resumed = Mutex(false)
                    connection.receive(minimumIncompleteLength: 1, maximumLength: 16384) { data, _, isComplete, error in
                        let first = resumed.withLock { done -> Bool in
                            guard !done else {
                                return false
                            }
                            done = true
                            return true
                        }
                        guard first else {
                            return
                        }
                        if let data, !data.isEmpty {
                            continuation.resume(returning: data)
                        } else if let error {
                            continuation
                                .resume(throwing: NetworkAdapterError
                                    .tailscaleLocalAPIUnavailable(error.localizedDescription))
                        } else if isComplete {
                            continuation.resume(returning: Data())
                        } else {
                            continuation.resume(returning: Data())
                        }
                    }
                }
            } onCancel: {
                connection.cancel()
            }
        } catch let adapterError as NetworkAdapterError {
            throw adapterError
        } catch {
            throw .tailscaleLocalAPIUnavailable(error.localizedDescription)
        }
    }

    private func parseHTTPResponseBody(_ raw: Data) throws(NetworkAdapterError) -> Data {
        let separator = Data("\r\n\r\n".utf8)
        guard let headerRange = raw.range(of: separator) else {
            throw .tailscaleLocalAPIUnavailable("malformed HTTP response from LocalAPI socket")
        }
        let headerData = raw[..<headerRange.lowerBound]
        guard let headerString = String(bytes: headerData, encoding: .utf8) else {
            throw .tailscaleLocalAPIUnavailable("non-UTF8 HTTP header from LocalAPI socket")
        }
        let headerLines = headerString.components(separatedBy: "\r\n")
        guard let statusLine = headerLines.first, statusLine.contains(" 200 ") else {
            throw .tailscaleLocalAPIUnavailable("LocalAPI socket returned non-200 status")
        }
        let body = Data(raw[headerRange.upperBound...])
        let isChunked = headerLines.dropFirst().contains { line in
            line.lowercased().hasPrefix("transfer-encoding:") && line.lowercased().contains("chunked")
        }
        let payload = isChunked ? try decodeChunkedHTTPBody(body) : body
        guard payload.count <= TailscaleLocalAPIParser.maxResponseBytes else {
            throw .tailscaleLocalAPIUnavailable("LocalAPI response exceeded size limit")
        }
        return payload
    }

    private func decodeChunkedHTTPBody(_ data: Data) throws(NetworkAdapterError) -> Data {
        var result = Data()
        var cursor = data.startIndex
        let crlf = Data("\r\n".utf8)
        while cursor < data.endIndex {
            guard let lineRange = data.range(of: crlf, in: cursor ..< data.endIndex),
                  let sizeText = String(bytes: data[cursor ..< lineRange.lowerBound], encoding: .utf8)?
                      .split(separator: ";").first?
                      .trimmingCharacters(in: .whitespaces),
                  let chunkSize = Int(sizeText, radix: 16)
            else {
                throw .tailscaleLocalAPIUnavailable("invalid chunked LocalAPI response")
            }
            cursor = lineRange.upperBound
            if chunkSize == 0 {
                return result
            }
            guard chunkSize >= 0,
                  cursor + chunkSize <= data.endIndex,
                  result.count + chunkSize <= TailscaleLocalAPIParser.maxResponseBytes
            else {
                throw .tailscaleLocalAPIUnavailable("chunk size out of bounds")
            }
            result.append(data[cursor ..< (cursor + chunkSize)])
            cursor += chunkSize
            if cursor + 2 <= data.endIndex, data[cursor ..< (cursor + 2)] == crlf {
                cursor += 2
            }
        }
        return result
    }
#endif
