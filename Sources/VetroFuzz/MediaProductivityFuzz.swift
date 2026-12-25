import CoreProtocol
import Foundation
import TransportCore

struct MediaProductivityFuzz {
    static let streamSalt: UInt64 = 0xB052_F022_15AA_0007

    private static let nameAlphabet: [Character] = Array("abcdefghijklmnopqrstuvwxyz0123456789-_.")
    private static let mutationAlphabet: [UInt8] = [0, 1, 2, 3, 4, 9, 18, 19, 20, 21, 22, 23, 24, 25, 0x2F, 0x3A, 0xFF]

    private let bulkSeeds: [[UInt8]]
    private let controlSeeds: [[UInt8]]

    init() throws {
        let id = FileTransferID(UUID(uuidString: "00000000-0000-4000-8000-000000000502") ?? UUID())
        let offer = try FileOffer(
            transferID: id,
            name: TransferBasename("deck-export.pdf"),
            size: FileByteCount(64 * 1024),
            digest: FileSHA256Digest(Data(repeating: 0x3C, count: FileSHA256Digest.byteCount))
        )
        let chunk = try FileChunk(transferID: id, offset: 0, bytes: Data(repeating: 0x11, count: 64))
        let image = try ClipboardImageOffer(
            transferID: id,
            copy: ClipboardRevision(generation: 1, revision: 2),
            type: .png,
            width: 640,
            height: 480,
            size: FileByteCount(4096),
            digest: offer.digest
        )
        bulkSeeds = try [
            BulkFrame.offer(offer).encode(),
            BulkFrame.chunk(chunk).encode(),
            BulkFrame.complete(id).encode(),
            BulkFrame.cancel(id, .creditTimeout).encode(),
            BulkFrame.imageOffer(image).encode()
        ].map { Array($0) }

        let requestID = UUID(uuidString: "00000000-0000-4000-8000-000000000503") ?? UUID()
        let terminalBundle = try FrontmostAppBundleID("com.apple.Terminal")
        controlSeeds = try [
            ControlMessage.clientActivity(.foreground).encode(),
            ControlMessage.clientActivity(.privacyLocked).encode(),
            ControlMessage.setAudioEnabled(true).encode(),
            ControlMessage.setMacCursorShown(false).encode(),
            ControlMessage.audioState(.streaming(codec: .opus, sampleRateHz: 48000, channelCount: 2)).encode(),
            ControlMessage.audioState(.silent(.clientInactive)).encode(),
            ControlMessage.fileTransfer(.credit(id, creditLimit: 128 * 1024)).encode(),
            ControlMessage.fileTransfer(.saved(id, savedName: "deck-export (1).pdf")).encode(),
            ControlMessage.fileTransfer(.failed(id, .viewOnly)).encode(),
            ControlMessage.fileTransfer(.needsSpace(id, missingBytes: 3_200_000_000)).encode(),
            ControlMessage.clipboardFromHost(generation: 1, revision: 1, text: "host clipboard").encode(),
            ControlMessage.setClipboardSync(enabled: true, generation: 1).encode(),
            ControlMessage.clipboardPush(requestID: requestID, text: "client clipboard").encode(),
            ControlMessage.clipboardPushResult(requestID: requestID, .applied).encode(),
            ControlMessage.clipboardPushResult(requestID: requestID, .viewOnly).encode(),
            ControlMessage.frontmostApp(terminalBundle).encode(),
            ControlMessage.frontmostApp(nil).encode(),
            ControlMessage.clipboard(.imageStatus(.credit(id, creditLimit: 4096))).encode(),
            ControlMessage.clipboard(.notice(ClipboardRevision(generation: 1, revision: 2), .textTooLarge)).encode()
        ].map { Array($0) }
    }

    func roundTripGenerated(rng: inout SplitMix64) {
        let id = FileTransferID(UUID())
        let rawName = "f" + rng.nextString(from: Self.nameAlphabet, maxLength: 32)
        if let name = try? TransferBasename(rawName),
           let size = try? FileByteCount(1 + (rng.next() % FileByteCount.maximum)),
           let digest = try? FileSHA256Digest(rng.nextBytes(maxLength: 32)) {
            let offer = BulkFrame.offer(FileOffer(transferID: id, name: name, size: size, digest: digest))
            if let encoded = try? offer.encode(), let decoded = try? BulkFrame.decode(encoded) {
                precondition(decoded == offer, "BulkFrame.offer round-trip law failed.")
            }
        }
        let chunkSize = 1 + rng.nextIndex(below: 256)
        let offset = rng.next() % (FileByteCount.maximum - UInt64(chunkSize))
        if let chunk = try? FileChunk(
            transferID: id,
            offset: offset,
            bytes: Data(repeating: UInt8(truncatingIfNeeded: rng.next()), count: chunkSize)
        ) {
            let frame = BulkFrame.chunk(chunk)
            if let encoded = try? frame.encode(), let decoded = try? BulkFrame.decode(encoded) {
                precondition(decoded == frame, "BulkFrame.chunk round-trip law failed.")
            }
        }
        fuzzMediaLaneQueues(rng: &rng)
        fuzzClipboardAndDictation(rng: &rng)
    }

    private func fuzzClipboardAndDictation(rng: inout SplitMix64) {
        let rawText = rng.nextString(from: Self.nameAlphabet + ["\r", "\n", " "], maxLength: 96)
        let chunks = DictationChunker.chunks(rawText, maxBytes: 17)
        for chunk in chunks {
            precondition(!chunk.isEmpty && chunk.utf8.count <= 17, "DictationChunker violated byte bound.")
            precondition(!chunk.unicodeScalars.contains("\r") && !chunk.unicodeScalars.contains("\n"))
        }
        precondition(chunks.joined() == DictationChunker.stripLineBreaks(rawText), "DictationChunker lost text.")

        let revision = 1 + (rng.next() % 1000)
        let clipMsg = ControlMessage.clipboardFromHost(
            generation: max(1, revision % 16),
            revision: revision,
            text: rawText
        )
        if let encoded = try? clipMsg.encode(), let decoded = try? ControlMessage.decode(encoded) {
            precondition(decoded == clipMsg, "clipboardFromHost round-trip law failed.")
        }
        let bundleText = "com." + rng.nextString(from: Self.nameAlphabet, maxLength: 32)
        if let bundle = try? FrontmostAppBundleID(bundleText) {
            let appMsg = ControlMessage.frontmostApp(bundle)
            if let encoded = try? appMsg.encode(), let decoded = try? ControlMessage.decode(encoded) {
                precondition(decoded == appMsg, "frontmostApp round-trip law failed.")
            }
            _ = ShortcutPreset.forFrontmostApp(bundle)
        }
    }

    private func fuzzMediaLaneQueues(rng: inout SplitMix64) {
        let limits = MediaLaneLimits(audioPackets: 4, audioBytes: 128, bulkFrames: 4, bulkBytes: 128)
        var queues = MediaLaneQueues(limits: limits)
        var expectedBulk: [Data] = []
        for _ in 0 ..< 16 {
            let hadKeyframe = queues.pendingVideoIsKeyframe
            let action = rng.nextIndex(below: 6)
            switch action {
            case 0:
                if let frame = try? WireFrame(channel: .video, payload: Data([1])) {
                    _ = queues.enqueue(frame, isKeyframe: rng.nextIndex(below: 2) == 0)
                }
            case 1:
                let size = 1 + rng.nextIndex(below: 160)
                if let frame = try? WireFrame(channel: .audio, payload: Data(repeating: 0x11, count: size)) {
                    _ = queues.enqueue(frame, isKeyframe: false)
                }
                precondition(!hadKeyframe || queues.pendingVideoIsKeyframe, "Audio evicted pending video keyframe.")
            case 2:
                let size = 1 + rng.nextIndex(below: 160)
                let payload = Data(repeating: UInt8(truncatingIfNeeded: rng.next()), count: size)
                if let frame = try? WireFrame(channel: .bulk, payload: payload),
                   queues.enqueue(frame, isKeyframe: false) == .queued {
                    expectedBulk.append(payload)
                }
                precondition(!hadKeyframe || queues.pendingVideoIsKeyframe, "Bulk evicted pending video keyframe.")
            case 3:
                if let dequeued = queues.dequeue(), dequeued.channel == .bulk {
                    precondition(
                        !expectedBulk.isEmpty && expectedBulk.removeFirst() == dequeued.payload,
                        "Bulk FIFO violated."
                    )
                }
            case 4:
                queues.flushAudio()
                precondition(
                    queues.snapshot.pendingAudioPackets == 0 && queues.snapshot.queuedAudioBytes == 0,
                    "Audio flush failed."
                )
            default:
                break
            }
            let snap = queues.snapshot
            precondition(snap.pendingVideoFrames <= 1, "Video bound exceeded.")
            precondition(snap.pendingAudioPackets <= limits.audioPackets, "Audio packet bound exceeded.")
            precondition(snap.queuedAudioBytes <= limits.audioBytes, "Audio byte bound exceeded.")
            precondition(snap.pendingBulkFrames <= limits.bulkFrames, "Bulk frame bound exceeded.")
            precondition(snap.queuedBulkBytes <= limits.bulkBytes, "Bulk byte bound exceeded.")
        }
    }

    func decodeMutatedSeeds(rng: inout SplitMix64) -> Int {
        var accepted = 0
        let bulkSeed = bulkSeeds[rng.nextIndex(below: bulkSeeds.count)]
        let mutatedBulk = Data(rng.mutate(bulkSeed, alphabet: Self.mutationAlphabet))
        if let decoded = try? BulkFrame.decode(mutatedBulk),
           let reencoded = try? decoded.encode(),
           let redecoded = try? BulkFrame.decode(reencoded) {
            precondition(redecoded == decoded, "Mutated BulkFrame round-trip law failed.")
            accepted += 1
        }

        let controlSeed = controlSeeds[rng.nextIndex(below: controlSeeds.count)]
        let mutatedControl = Data(rng.mutate(controlSeed, alphabet: Self.mutationAlphabet))
        if let decoded = try? ControlMessage.decode(mutatedControl),
           let reencoded = try? decoded.encode(),
           let redecoded = try? ControlMessage.decode(reencoded) {
            precondition(redecoded == decoded, "Mutated productivity ControlMessage round-trip law failed.")
            accepted += 1
        }
        return accepted
    }
}
