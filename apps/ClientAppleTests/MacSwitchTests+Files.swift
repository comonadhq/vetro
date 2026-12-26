import CoreProtocol
import CryptoNoise
import Foundation
import NetworkAdapters
import Testing
@testable import VetroClient

extension MacSwitchTests {
    enum FileStop: CaseIterable {
        case anotherMac
        case endSession
        case noNetwork
    }

    @Test(
        "A file that stops keeps its message with its Mac until Dismiss [control:file-stopped-message]",
        arguments: FileStop.allCases
    )
    func stoppedFileKeepsItsMessage(stop: FileStop) async throws {
        let home = ProductivityTransportDouble(stopCreditAfterInitial: true)
        try await withTwoMacs([home, ProductivityTransportDouble()]) { rig in
            let store = rig.store
            let file = try uploadFile(byteCount: 192 * 1024)
            defer { try? FileManager.default.removeItem(at: file.deletingLastPathComponent()) }
            let send = Task { await store.sendFile(at: file) }
            try await waitForClientCondition(label: "the first part of the file") {
                await home.sentFileBytes >= FileReceiveLedger.creditWindowBytes
            }
            switch stop {
            case .anotherMac: break
            case .endSession: await store.disconnect(reason: "user disconnected")
            case .noNetwork:
                await store.handleNetworkPathChange(NetworkPathSnapshot(isSatisfied: false, kind: .unsatisfied))
                store.cancelFailover()
            }
            let message = "report.pdf for Home Mac: The connection ended. Connect, then send the file again."
            if stop != .anotherMac {
                await send.value
                #expect(store.unfinishedFileText.map { String(localized: $0) } == message)
                #expect(try await firstScreenText(of: store).contains("Dismiss"))
            }

            await store.switchMac(to: rig.work)
            try await rig.waitUntilConnected(to: rig.work)
            await send.value
            #expect(store.fileTransferProgress == .failed(fileName: "report.pdf", failure: .disconnected))
            #expect(store.fileTransferText.map { String(localized: $0) } == message)

            await store.disconnect(reason: "user disconnected")
            store.dismissFileTransferProgress()
            #expect(store.fileTransferText == nil)
            #expect(try await !firstScreenText(of: store).contains("Dismiss"))
        }
    }

    @Test("A file that the phone only prepares also keeps its message [control:file-stopped-early]")
    func preparedFileKeepsItsMessage() async throws {
        try await withTwoMacs([ProductivityTransportDouble()]) { rig in
            rig.store.productivity.fileTransferMac = rig.home
            rig.store.productivity.fileTransferProgress = .preparing(fileName: "report.pdf")
            await rig.store.disconnect(reason: "user disconnected")
            #expect(rig.store.fileTransferProgress == .failed(fileName: "report.pdf", failure: .disconnected))
        }
    }

    @Test(
        "A saved file loses its message at a different Mac, an unconfirmed one keeps it [control:file-sent-message]",
        arguments: [true, false]
    )
    func sentFileMessageBelongsToItsMac(isConfirmed: Bool) async throws {
        let home = ProductivityTransportDouble(suppressFinalConfirmation: !isConfirmed)
        try await withTwoMacs([home, ProductivityTransportDouble(), ProductivityTransportDouble()]) { rig in
            let store = rig.store
            let file = try uploadFile(byteCount: 64 * 1024)
            defer { try? FileManager.default.removeItem(at: file.deletingLastPathComponent()) }
            let send = Task { await store.sendFile(at: file) }
            try await waitForClientCondition(label: "the whole file") {
                switch store.fileTransferProgress {
                case .saved: isConfirmed
                case .verifying: !isConfirmed
                case .idle, .preparing, .loading, .sending, .unconfirmed, .failed, .unsent: false
                }
            }
            let message = isConfirmed
                ? "Saved report.pdf to Downloads on Home Mac"
                : "report.pdf sent to Home Mac. Check Downloads on that Mac."
            await store.disconnect(reason: "user disconnected")
            await send.value
            #expect(store.unfinishedFileText.map { String(localized: $0) } == (isConfirmed ? nil : message))
            try await store.connect(to: rig.home)
            try await rig.waitUntilConnected(to: rig.home)
            #expect(store.fileTransferText.map { String(localized: $0) } == message)

            await store.switchMac(to: rig.work)
            try await rig.waitUntilConnected(to: rig.work)
            #expect(store.fileTransferText.map { String(localized: $0) } == (isConfirmed ? nil : message))
            store.dismissFileTransferProgress()
            #expect(store.fileTransferText == nil)
        }
    }

    @Test("Each file message names its Mac, also with two Macs of one name [control:file-message-mac-name]")
    func eachFileMessageNamesItsMac() async throws {
        let id = FileTransferID(UUID())
        let messages: [(progress: ClientFileTransferProgress, text: String)] = [
            (.preparing(fileName: "a.pdf"), "Preparing a.pdf for Work Mac…"),
            (
                .sending(ClientFileSending(transferID: id, fileName: "a.pdf", sentBytes: 1, totalBytes: 4, speed: nil)),
                "Sending a.pdf to Work Mac (25%)"
            ),
            (.verifying(transferID: id, fileName: "a.pdf"), "Verifying a.pdf on Work Mac…"),
            (.saved(fileName: "a.pdf"), "Saved a.pdf to Downloads on Work Mac"),
            (.unconfirmed(fileName: "a.pdf"), "a.pdf sent to Work Mac. Check Downloads on that Mac."),
            (
                .failed(fileName: "a.pdf", failure: .storage),
                "a.pdf for Work Mac: The Mac could not save the file. Check its free space."
            ),
            (
                .unsent(fileName: "a.pdf", reason: .unreadable),
                "a.pdf for Work Mac: Vetro cannot read this file, or the file is empty. Choose another file."
            )
        ]
        for message in messages {
            let text = message.progress.summaryText(macName: "Work Mac").map { String(localized: $0) }
            #expect(text == message.text)
        }

        try await withTwoMacs([ProductivityTransportDouble()]) { rig in
            let store = rig.store
            let file = try uploadFile(byteCount: 1024)
            defer { try? FileManager.default.removeItem(at: file.deletingLastPathComponent()) }
            await store.sendFile(at: file)
            #expect(store.fileTransferText.map { String(localized: $0) } == "Saved report.pdf to Downloads on Home Mac")

            try await store.hostStore.saveHost(PairedHostRecord(
                hostName: "Home Mac",
                publicKeyHex: NoisePrivateKey().publicKey.hexString,
                endpoints: ["lan://192.168.1.20:47800"],
                pairedAtUnixSeconds: 100,
                lastConnectedAtUnixSeconds: nil
            ))
            await store.loadPairedHosts()
            #expect(store.fileTransferText.map { String(localized: $0) }
                == "Saved report.pdf to Downloads on Home Mac (127.0.0.1:54321)")

            await store.disconnect(reason: "user disconnected")
            await store.sendFile(at: file)
            #expect(store.fileTransferText.map { String(localized: $0) }
                == "report.pdf for Home Mac (127.0.0.1:54321): "
                + "The connection ended. Connect, then send the file again.")
        }
    }

    @Test("Try Again sends photos only to the Mac that they started for [control:client-photos-one-mac]")
    func photosGoToNoOtherMac() async throws {
        let home = ProductivityTransportDouble(stopCreditAfterInitial: true)
        let work = ProductivityTransportDouble()
        try await withTwoMacs([home, work, ProductivityTransportDouble()]) { rig in
            let store = rig.store
            let photo = SamplePhoto("P1", files: ["P1.HEIC": Data(repeating: 7, count: 192 * 1024)])
            let send = Task { await store.sendPhotos([photo]) }
            try await waitForClientCondition(label: "the first part of the photo") {
                await home.sentFileBytes >= FileReceiveLedger.creditWindowBytes
            }
            store.closePhotos()
            await store.switchMac(to: rig.work)
            try await rig.waitUntilConnected(to: rig.work)
            await send.value
            #expect(store.productivity.photos.rows.map(\.state) == [.failed(.disconnected)])
            #expect(!store.canTryPhotosAgain)
            await store.tryPhotosAgain()
            #expect(await work.sentFileBytes == 0)

            await store.switchMac(to: rig.home)
            try await rig.waitUntilConnected(to: rig.home)
            #expect(store.canTryPhotosAgain)
        }
    }

    @Test("Free Up Space shows only on the Mac that is full [control:client-space-one-mac]")
    func freeUpSpaceBelongsToTheFullMac() async throws {
        try await withTwoMacs([ProductivityTransportDouble(), ProductivityTransportDouble()]) { rig in
            let store = rig.store
            let full = UnsentFileReason.macNeedsSpace(missingBytes: 1)
            store.productivity.fileTransferMac = rig.home
            store.productivity.fileTransferProgress = .unsent(fileName: "a", reason: full)
            let row = store.productivity.photos.start(["P1"], for: rig.home.publicKeyHex)[0]
            store.productivity.photos.change(row, to: .unsent(full))
            #expect(store.offersSpaceForFile && store.offersSpaceForPhotos)

            await store.switchMac(to: rig.work)
            try await rig.waitUntilConnected(to: rig.work)
            #expect(!store.offersSpaceForFile && !store.offersSpaceForPhotos)
            #expect(store.fileTransferText != nil)
        }
    }

    private func firstScreenText(of store: WorkspaceStore) async throws -> String {
        try await recognizeRenderedLines(
            in: WorkspaceRootView(store: store, observesHardwareInput: false),
            style: .light
        ).map(\.text).joined(separator: " ")
    }

    private func uploadFile(byteCount: Int) throws -> URL {
        let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let file = folder.appending(path: "report.pdf")
        try Data(repeating: 7, count: byteCount).write(to: file)
        return file
    }
}
