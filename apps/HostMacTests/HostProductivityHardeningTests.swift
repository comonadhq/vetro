import CapturePipeline
import CoreProtocol
import CryptoKit
import CryptoNoise
import Foundation
import InputEngine
import NetworkAdapters
import Synchronization
import Testing
@testable import VetroHost

private actor StagingPauseGate {
    private var paused = false
    private var enteredWaiter: CheckedContinuation<Void, Never>?
    private var releaseWaiters: [CheckedContinuation<Void, Never>] = []

    func enterAndWait() async {
        paused = true
        let waiter = enteredWaiter
        enteredWaiter = nil
        waiter?.resume()
        await withCheckedContinuation { continuation in
            if paused {
                releaseWaiters.append(continuation)
            } else {
                continuation.resume()
            }
        }
    }

    func waitUntilEntered() async {
        if paused {
            return
        }
        await withCheckedContinuation { continuation in
            if paused {
                continuation.resume()
            } else {
                enteredWaiter = continuation
            }
        }
    }

    func release() {
        paused = false
        let waiters = releaseWaiters
        releaseWaiters.removeAll()
        for waiter in waiters {
            waiter.resume()
        }
    }
}

private actor GatedCommitDownloadsStaging: DownloadsStaging {
    private let inner: LocalDownloadsStaging
    private let gate: StagingPauseGate

    init(downloadsDirectory: URL, gate: StagingPauseGate) {
        inner = LocalDownloadsStaging(downloadsDirectory: downloadsDirectory)
        self.gate = gate
    }

    func openStaging(for offer: FileOffer, sessionID: UUID) async throws(DownloadsStagingError) -> URL {
        try await inner.openStaging(for: offer, sessionID: sessionID)
    }

    func append(_ bytes: Data, to staging: URL) async throws(DownloadsStagingError) {
        try await inner.append(bytes, to: staging)
    }

    func commitExclusive(
        staging: URL,
        name: TransferBasename,
        authorityGate: CommitAuthorityGate
    ) async -> DownloadsCommitResult {
        await gate.enterAndWait()
        return await inner.commitExclusive(staging: staging, name: name, authorityGate: authorityGate)
    }

    func discard(staging: URL) async {
        await inner.discard(staging: staging)
    }
}

@Suite("Host Productivity Hardening (Sol 6.2 S1/S2/S3/S5/S8)", .serialized, .timeLimit(.minutes(1)))
@MainActor
struct HostProductivityHardeningTests {
    @Test("S1: Turning on View-Only during commit fsync blocks link into Downloads")
    func viewOnlyDuringCommitBlocksLinkIntoDownloads() async throws {
        let downloadsDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("vetro-host-s1-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: downloadsDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: downloadsDir) }

        let gate = StagingPauseGate()
        let staging = GatedCommitDownloadsStaging(downloadsDirectory: downloadsDir, gate: gate)
        let statuses = Mutex<[FileTransferStatus]>([])
        let receiver = HostFileReceiver(staging: staging) { status, _ in
            statuses.withLock { $0.append(status) }
        }

        let sessionID = UUID()
        let body = Data(repeating: 0xAB, count: 4096)
        let digest = try FileSHA256Digest(Data(SHA256.hash(data: body)))
        let offer = try FileOffer(
            transferID: FileTransferID(UUID()),
            name: TransferBasename("secret.txt"),
            size: FileByteCount(UInt64(body.count)),
            digest: digest
        )

        await receiver.receive(.offer(offer), sessionID: sessionID, authority: .interactive(sessionID: sessionID))
        try await receiver.receive(
            .chunk(FileChunk(transferID: offer.transferID, offset: 0, bytes: body)),
            sessionID: sessionID,
            authority: .interactive(sessionID: sessionID)
        )

        let completeTask = Task {
            await receiver.receive(
                .complete(offer.transferID),
                sessionID: sessionID,
                authority: .interactive(sessionID: sessionID)
            )
        }
        await gate.waitUntilEntered()
        await receiver.revoke(sessionID: sessionID, failure: .viewOnly, notifyClient: true)
        await gate.release()
        await completeTask.value

        let destURL = downloadsDir.appendingPathComponent("secret.txt")
        #expect(!FileManager.default.fileExists(atPath: destURL.path))
        let stagingDir = downloadsDir.appendingPathComponent(".vetro-staging", isDirectory: true)
        let leftover = (try? FileManager.default.contentsOfDirectory(atPath: stagingDir.path)) ?? []
        #expect(leftover.isEmpty)
    }
}
