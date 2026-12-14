import CoreProtocol
import CryptoKit
import Darwin
import Foundation
import Synchronization

final class HostUpdateLoopbackArchiveServer: Sendable {
    private struct State {
        var listenFD: Int32
        var isStopped = false
    }

    let downloadURL: URL
    private let archiveFileURL: URL
    private let fileSize: Int64
    private let expectedPath: String
    private let fileName: String
    private let state: Mutex<State>

    static func start(archiveFileURL: URL) -> HostUpdateLoopbackArchiveServer? {
        guard let values = try? archiveFileURL.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey]),
              values.isRegularFile == true,
              let size = values.fileSize,
              size > 0
        else {
            return nil
        }
        let listenFD = Darwin.socket(AF_INET, SOCK_STREAM, 0)
        guard listenFD >= 0 else {
            return nil
        }
        var reuse: Int32 = 1
        _ = Darwin.setsockopt(listenFD, SOL_SOCKET, SO_REUSEADDR, &reuse, socklen_t(MemoryLayout<Int32>.size))
        var noSigPipe: Int32 = 1
        _ = Darwin.setsockopt(listenFD, SOL_SOCKET, SO_NOSIGPIPE, &noSigPipe, socklen_t(MemoryLayout<Int32>.size))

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
        guard bindResult == 0, Darwin.listen(listenFD, 4) == 0 else {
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

        let tokenBytes = SymmetricKey(size: .bits256).withUnsafeBytes { Data($0) }
        let token = tokenBytes.map { String(format: "%02x", $0) }.joined()
        let fileName = Self.safeHeaderFileName(archiveFileURL.lastPathComponent)
        let expectedPath = "/\(token)/\(fileName)"
        guard let url = URL(string: "http://127.0.0.1:\(port)\(expectedPath)") else {
            Darwin.close(listenFD)
            return nil
        }
        let server = HostUpdateLoopbackArchiveServer(
            listenFD: listenFD,
            downloadURL: url,
            archiveFileURL: archiveFileURL,
            fileSize: Int64(size),
            expectedPath: expectedPath,
            fileName: fileName
        )
        server.startAcceptLoop()
        return server
    }

    private init(
        listenFD: Int32,
        downloadURL: URL,
        archiveFileURL: URL,
        fileSize: Int64,
        expectedPath: String,
        fileName: String
    ) {
        self.downloadURL = downloadURL
        self.archiveFileURL = archiveFileURL
        self.fileSize = fileSize
        self.expectedPath = expectedPath
        self.fileName = fileName
        state = Mutex(State(listenFD: listenFD))
    }

    deinit {
        stop()
    }

    func stop() {
        let fdToClose = state.withLock { current -> Int32 in
            current.isStopped = true
            let existing = current.listenFD
            current.listenFD = -1
            return existing
        }
        if fdToClose >= 0 {
            _ = Darwin.shutdown(fdToClose, SHUT_RDWR)
            Darwin.close(fdToClose)
        }
    }

    private func startAcceptLoop() {
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            var handled = 0
            while handled < 8 {
                guard let self else { return }
                let listenFD = self.state.withLock { $0.isStopped ? -1 : $0.listenFD }
                guard listenFD >= 0 else { return }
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
                handled += 1
                self.serve(clientFD: clientFD)
                Darwin.close(clientFD)
            }
        }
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
