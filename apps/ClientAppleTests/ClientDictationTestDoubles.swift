import CoreProtocol
import Foundation
import Synchronization
@testable import VetroClient

@MainActor
final class FakeClientPasteboard: ClientPasteboardAccessing {
    private var storedText: String?
    private(set) var readCount = 0
    private(set) var writeCount = 0
    private(set) var writtenValues: [String] = []
    private(set) var writtenImages: [(type: ClipboardImageType, data: Data)] = []
    var image: (type: ClipboardImageType, data: Data)?

    init(initialText: String? = nil) {
        storedText = initialText
    }

    var changeCount = 0
    var duringCopy: (() async throws -> Void)?

    var imageType: ClipboardImageType? {
        image?.type
    }

    func copyImage(_ type: ClipboardImageType, into folder: URL) async throws -> URL {
        guard let image, image.type == type else {
            throw CocoaError(.fileReadUnknown)
        }
        try await duringCopy?()
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let url = folder.appending(path: "copied.\(type.fileExtension)")
        try image.data.write(to: url)
        return url
    }

    func writeImage(_ data: Data, type: ClipboardImageType) {
        writtenImages.append((type, data))
    }

    func readString() -> String? {
        readCount += 1
        return storedText
    }

    func writeString(_ text: String) {
        writeCount += 1
        storedText = text
        writtenValues.append(text)
    }

    func setLocalValueForTest(_ text: String?) {
        storedText = text
    }
}

struct StubDictationBiometricPort: BiometricAuthPort {
    let succeeds: Bool

    func canEvaluateBiometrics() -> Bool {
        true
    }

    func authenticate(reason _: String) async -> BiometricAuthOutcome {
        succeeds ? .authenticated : .cancelled
    }
}

final class RecordingAudioSessionModeApplier: ClientAudioSessionModeApplying, @unchecked Sendable {
    private let lock = Mutex(())
    private var modes: [ClientAudioSessionMode] = []

    var appliedModes: [ClientAudioSessionMode] {
        lock.withLock { _ in modes }
    }

    func apply(_ mode: ClientAudioSessionMode) throws {
        lock.withLock { _ in modes.append(mode) }
    }
}
