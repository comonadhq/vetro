import CoreProtocol
import CryptoKit
import Darwin
import Foundation
import Synchronization

final class LoopbackOwnedSocket: @unchecked Sendable {
    let rawValue: Int32
    private let openFD: Mutex<Int32?>
    private let shutdownFD: @Sendable (Int32) -> Void
    private let closeFD: @Sendable (Int32) -> Void

    init(
        _ rawValue: Int32,
        shutdownFD: @escaping @Sendable (Int32) -> Void = { _ = Darwin.shutdown($0, SHUT_RDWR) },
        closeFD: @escaping @Sendable (Int32) -> Void = { _ = Darwin.close($0) }
    ) {
        self.rawValue = rawValue
        openFD = Mutex(rawValue)
        self.shutdownFD = shutdownFD
        self.closeFD = closeFD
    }

    func shutdown() {
        openFD.withLock { activeFD in
            guard let activeFD else { return }
            shutdownFD(activeFD)
        }
    }

    func close() {
        openFD.withLock { activeFD in
            guard let fd = activeFD else { return }
            activeFD = nil
            closeFD(fd)
        }
    }

    deinit {
        close()
    }
}

final class HostUpdateLoopbackArchiveServer: @unchecked Sendable {
    private struct State {
        var isStopped = false
        var acceptSource: (any DispatchSourceRead)?
        var activeClients: [ObjectIdentifier: LoopbackOwnedSocket] = [:]
        var handledConnections = 0
    }

    private static let maxConnections = 32

    let downloadURL: URL
    private let archiveFileURL: URL
    private let fileSize: Int64
    private let expectedPath: String
    private let fileName: String
    private let acceptQueue = DispatchQueue(label: "uk.co.comonad.vetro.host.update.loopback.accept")
    private let clientQueue: DispatchQueue
    private let onClientQueued: (@Sendable () -> Void)?
    private let state = Mutex(State())

    static func start(
        archiveFileURL: URL,
        clientQueue: DispatchQueue? = nil,
        onClientQueued: (@Sendable () -> Void)? = nil
    ) -> HostUpdateLoopbackArchiveServer? {
        guard let values = try? archiveFileURL.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey]),
              values.isRegularFile == true,
              let size = values.fileSize,
              size > 0,
              let bound = bindLoopbackListener()
        else {
            return nil
        }
        let tokenBytes = SymmetricKey(size: .bits256).withUnsafeBytes { Data($0) }
        let token = tokenBytes.map { String(format: "%02x", $0) }.joined()
        let fileName = Self.safeHeaderFileName(archiveFileURL.lastPathComponent)
        let expectedPath = "/\(token)/\(fileName)"
        guard let url = URL(string: "http://127.0.0.1:\(bound.port)\(expectedPath)") else {
            Darwin.close(bound.listenFD)
            return nil
        }
        let server = HostUpdateLoopbackArchiveServer(
            downloadURL: url,
            archiveFileURL: archiveFileURL,
            fileSize: Int64(size),
            expectedPath: expectedPath,
            fileName: fileName,
            clientQueue: clientQueue ?? DispatchQueue(
                label: "uk.co.comonad.vetro.host.update.loopback.client",
                qos: .userInitiated,
                attributes: .concurrent
            ),
            onClientQueued: onClientQueued
        )
        server.startAcceptSource(listenFD: bound.listenFD)
        return server
    }

    private static func bindLoopbackListener() -> (listenFD: Int32, port: UInt16)? {
        let listenFD = Darwin.socket(AF_INET, SOCK_STREAM, 0)
        guard listenFD >= 0 else {
            return nil
        }
        var reuse: Int32 = 1
        _ = Darwin.setsockopt(listenFD, SOL_SOCKET, SO_REUSEADDR, &reuse, socklen_t(MemoryLayout<Int32>.size))
        var noSigPipe: Int32 = 1
        _ = Darwin.setsockopt(listenFD, SOL_SOCKET, SO_NOSIGPIPE, &noSigPipe, socklen_t(MemoryLayout<Int32>.size))
        let flags = Darwin.fcntl(listenFD, F_GETFL, 0)
        guard flags >= 0, Darwin.fcntl(listenFD, F_SETFL, flags | O_NONBLOCK) == 0 else {
            Darwin.close(listenFD)
            return nil
        }
        var address = sockaddr_in()
        address.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        address.sin_family = sa_family_t(AF_INET)
        address.sin_port = 0
        address.sin_addr = in_addr(s_addr: in_addr_t(INADDR_LOOPBACK).bigEndian)
        let bindResult = withUnsafePointer(to: &address) { pointer in
            pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) { sockPtr in
                Darwin.bind(listenFD, sockPtr, socklen_t(MemoryLayout<sockaddr_in>.size))
            }
        }
        guard bindResult == 0, Darwin.listen(listenFD, 8) == 0 else {
            Darwin.close(listenFD)
            return nil
        }
        var boundAddress = sockaddr_in()
        var addressLength = socklen_t(MemoryLayout<sockaddr_in>.size)
        let nameResult = withUnsafeMutablePointer(to: &boundAddress) { pointer in
            pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) { sockPtr in
                Darwin.getsockname(listenFD, sockPtr, &addressLength)
            }
        }
        let port = UInt16(bigEndian: boundAddress.sin_port)
        guard nameResult == 0, port != 0 else {
            Darwin.close(listenFD)
            return nil
        }
        return (listenFD, port)
    }

    private init(
        downloadURL: URL,
        archiveFileURL: URL,
        fileSize: Int64,
        expectedPath: String,
        fileName: String,
        clientQueue: DispatchQueue,
        onClientQueued: (@Sendable () -> Void)?
    ) {
        self.downloadURL = downloadURL
        self.archiveFileURL = archiveFileURL
        self.fileSize = fileSize
        self.expectedPath = expectedPath
        self.fileName = fileName
        self.clientQueue = clientQueue
        self.onClientQueued = onClientQueued
    }

    deinit {
        stop()
    }

    func stop() {
        let cleanup: (clients: [LoopbackOwnedSocket], source: (any DispatchSourceRead)?) = state.withLock { current in
            current.isStopped = true
            let clients = Array(current.activeClients.values)
            current.activeClients.removeAll()
            let existing = current.acceptSource
            current.acceptSource = nil
            return (clients, existing)
        }
        for client in cleanup.clients {
            client.shutdown()
        }
        cleanup.source?.cancel()
    }

    private func startAcceptSource(listenFD: Int32) {
        let source = DispatchSource.makeReadSource(fileDescriptor: listenFD, queue: acceptQueue)
        source.setEventHandler { [weak self] in
            self?.acceptPendingConnections(on: listenFD)
        }
        source.setCancelHandler {
            Darwin.close(listenFD)
        }
        let shouldResume = state.withLock { current -> Bool in
            guard !current.isStopped else {
                return false
            }
            current.acceptSource = source
            return true
        }
        if shouldResume {
            source.resume()
        } else {
            source.cancel()
            source.resume()
        }
    }

    private func acceptPendingConnections(on listenFD: Int32) {
        while true {
            var peerAddr = sockaddr_in()
            var peerLen = socklen_t(MemoryLayout<sockaddr_in>.size)
            let clientFD = withUnsafeMutablePointer(to: &peerAddr) { pointer in
                pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) { sockPtr in
                    Darwin.accept(listenFD, sockPtr, &peerLen)
                }
            }
            if clientFD < 0 {
                if errno == EINTR { continue }
                return
            }
            let ownedClient = LoopbackOwnedSocket(clientFD)
            let clientKey = ObjectIdentifier(ownedClient)
            let shouldServe = state.withLock { current -> Bool in
                guard !current.isStopped, current.handledConnections < Self.maxConnections else {
                    return false
                }
                current.handledConnections += 1
                current.activeClients[clientKey] = ownedClient
                return true
            }
            if !shouldServe {
                ownedClient.close()
                let reachedLimit = state.withLock { $0.handledConnections >= Self.maxConnections }
                if reachedLimit {
                    stop()
                }
                return
            }
            clientQueue.async { [weak self] in
                guard let self else {
                    ownedClient.close()
                    return
                }
                self.serveOwnedClient(ownedClient)
            }
            onClientQueued?()
        }
    }

    private func serveOwnedClient(_ ownedClient: LoopbackOwnedSocket) {
        let clientFD = ownedClient.rawValue
        let clientKey = ObjectIdentifier(ownedClient)
        defer {
            state.withLock { _ = $0.activeClients.removeValue(forKey: clientKey) }
            ownedClient.close()
        }
        guard !state.withLock({ $0.isStopped }) else {
            return
        }
        let clientFlags = Darwin.fcntl(clientFD, F_GETFL, 0)
        if clientFlags >= 0 {
            _ = Darwin.fcntl(clientFD, F_SETFL, clientFlags & ~O_NONBLOCK)
        }
        serve(clientFD: clientFD)
    }

    private func serve(clientFD: Int32) {
        var noSigPipe: Int32 = 1
        _ = Darwin.setsockopt(clientFD, SOL_SOCKET, SO_NOSIGPIPE, &noSigPipe, socklen_t(MemoryLayout<Int32>.size))
        var timeout = timeval(tv_sec: 10, tv_usec: 0)
        _ = Darwin.setsockopt(clientFD, SOL_SOCKET, SO_RCVTIMEO, &timeout, socklen_t(MemoryLayout<timeval>.size))
        _ = Darwin.setsockopt(clientFD, SOL_SOCKET, SO_SNDTIMEO, &timeout, socklen_t(MemoryLayout<timeval>.size))

        guard let requestLine = readRequestLine(from: clientFD) else {
            return
        }
        let parts = requestLine.split(separator: " ", omittingEmptySubsequences: true)
        guard parts.count >= 2 else {
            _ = writeAll(Data("HTTP/1.1 400 Bad Request\r\nConnection: close\r\n\r\n".utf8), to: clientFD)
            return
        }
        let method = String(parts[0])
        let path = String(parts[1])
        guard method == "GET" || method == "HEAD", path == expectedPath else {
            let notFound = "HTTP/1.1 404 Not Found\r\nContent-Length: 0\r\nConnection: close\r\n\r\n"
            _ = writeAll(Data(notFound.utf8), to: clientFD)
            return
        }
        let headers = [
            "HTTP/1.1 200 OK",
            "Content-Type: application/octet-stream",
            "Content-Length: \(fileSize)",
            "Content-Disposition: attachment; filename=\"\(fileName)\"",
            "Cache-Control: no-store",
            "Connection: close",
            "",
            ""
        ].joined(separator: "\r\n")
        guard writeAll(Data(headers.utf8), to: clientFD), method == "GET",
              let handle = try? FileHandle(forReadingFrom: archiveFileURL) else {
            return
        }
        defer { try? handle.close() }
        while true {
            guard let chunk = try? handle.read(upToCount: 65536), !chunk.isEmpty else {
                break
            }
            if !writeAll(chunk, to: clientFD) {
                break
            }
        }
    }

    private func readRequestLine(from clientFD: Int32) -> String? {
        var collected = Data()
        var buffer = [UInt8](repeating: 0, count: 2048)
        while collected.count < 8192 {
            let count = Darwin.read(clientFD, &buffer, buffer.count)
            if count <= 0 {
                if count < 0, errno == EINTR { continue }
                break
            }
            collected.append(contentsOf: buffer[0 ..< count])
            if let text = String(data: collected, encoding: .utf8),
               let endOfLine = text.range(of: "\r\n") {
                return String(text[..<endOfLine.lowerBound])
            }
        }
        return nil
    }

    private func writeAll(_ data: Data, to clientFD: Int32) -> Bool {
        data.withUnsafeBytes { rawBuffer in
            guard let base = rawBuffer.baseAddress else { return true }
            var offset = 0
            while offset < rawBuffer.count {
                let written = Darwin.write(clientFD, base.advanced(by: offset), rawBuffer.count - offset)
                if written < 0 {
                    if errno == EINTR { continue }
                    return false
                }
                if written == 0 { return false }
                offset += written
            }
            return true
        }
    }

    private static func safeHeaderFileName(_ raw: String) -> String {
        let filtered = raw.unicodeScalars.filter { scalar in
            CharacterSet.alphanumerics.contains(scalar) || scalar == "." || scalar == "-" || scalar == "_"
        }
        let name = String(String.UnicodeScalarView(filtered))
        return name.isEmpty ? "update.zip" : name
    }
}

extension SparkleHostUpdateController {
    func cleanupLoopbackArchiveDelivery() {
        loopbackArchiveServer?.stop()
        loopbackArchiveServer = nil
        verifiedPreflightArchive?.cleanupStagingDirectory()
        verifiedPreflightArchive = nil
    }

    func handleWillDownloadUpdate(request: NSMutableURLRequest? = nil) {
        guard case .silentInstalling = remotePhase else {
            return
        }
        if let request, let loopbackURL = loopbackArchiveServer?.downloadURL {
            request.url = loopbackURL
            request.cachePolicy = .reloadIgnoringLocalCacheData
        }
        downloadStartedAt = Date()
        preDownloadPersistentTokens = signatureVerifier.existingPersistentDownloadTokenNames(
            bundleIdentifier: hostBundleIdentifier
        )
        didVerifySparkleDownload = false
    }

    @discardableResult
    func handleDownloadedUpdate(isDeltaUpdate: Bool) -> Bool {
        guard case .silentInstalling = remotePhase else {
            return false
        }
        cleanupLoopbackArchiveDelivery()
        let forcePurge = didCancelRemote || !didCommitInstall || isDeltaUpdate
        let verified = verifyDownloadedArchiveBeforeExtraction(forcePurge: forcePurge)
        if verified {
            didVerifySparkleDownload = true
            return true
        }
        didVerifySparkleDownload = false
        allowSparkleRelaunch = false
        if !didCancelRemote {
            deferredHandoffFailureReason = .signatureInvalid
        }
        return false
    }

    func handleWillExtractUpdate() {
        guard case let .silentInstalling(expected) = remotePhase else {
            return
        }
        if !didVerifySparkleDownload || didCancelRemote || !didCommitInstall {
            _ = verifyDownloadedArchiveBeforeExtraction(forcePurge: true)
            didVerifySparkleDownload = false
            allowSparkleRelaunch = false
            if !didCancelRemote {
                deferredHandoffFailureReason = deferredHandoffFailureReason ?? .signatureInvalid
            }
            return
        }
        onRemoteEvent?(.installing(expected))
    }

    func verifyDownloadedArchiveBeforeExtraction(forcePurge: Bool = false) -> Bool {
        guard case let .ready(_, publicEDKeyBase64) = availability,
              let expectedSHA256 = expectedArchiveSHA256,
              let edSignature = expectedEdSignatureBase64,
              SystemHostUpdateSignatureVerifier.isValidBase64Ed25519Signature(edSignature)
        else {
            return false
        }
        let input = HostUpdateDownloadedArchiveCheckInput(
            bundleIdentifier: hostBundleIdentifier,
            expectedArchiveSHA256: expectedSHA256,
            expectedEdPublicKeyBase64: publicEDKeyBase64,
            expectedEdSignatureBase64: edSignature,
            minimumModifiedAt: downloadStartedAt ?? installStartedAt ?? Date(),
            preDownloadTokenNames: preDownloadPersistentTokens,
            forcePurge: forcePurge
        )
        return signatureVerifier.verifyAndPurgeUnverifiedPersistentDownloads(input)
    }

    func verifyDualSignature(for expected: HostUpdateVersionInfo) -> Bool {
        guard case let .ready(_, publicEDKeyBase64) = availability,
              let edSignature = expectedEdSignatureBase64,
              SystemHostUpdateSignatureVerifier.isValidBase64Ed25519Signature(edSignature)
        else {
            return false
        }
        let input = HostUpdateStagedVerificationInput(
            expectedVersion: expected,
            expectedEdPublicKeyBase64: publicEDKeyBase64,
            expectedEdSignatureBase64: edSignature,
            expectedArchiveSHA256: expectedArchiveSHA256,
            hostBundleURL: hostBundleURL,
            hostBundleIdentifier: hostBundleIdentifier,
            minimumModifiedAt: installStartedAt ?? Date()
        )
        return signatureVerifier.verifyStagedUpdate(input) == .verified
    }
}
