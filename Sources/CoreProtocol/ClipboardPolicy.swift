import Foundation

public struct HostClipboardEchoGuard: Equatable, Sendable {
    private var lastWrittenChangeCount: Int?
    private var lastSentChangeCount: Int?
    private var nextRevision: UInt64 = 1

    public init() {}

    public mutating func baseline(changeCount: Int) {
        lastSentChangeCount = changeCount
    }

    public mutating func recordHostWrite(changeCount: Int) {
        lastWrittenChangeCount = changeCount
    }

    public mutating func shouldSend(changeCount: Int, syncEnabled: Bool, activity: ClientActivity) -> Bool {
        guard syncEnabled else {
            return false
        }
        guard activity == .foreground else {
            lastSentChangeCount = changeCount
            return false
        }
        guard changeCount != lastWrittenChangeCount, changeCount != lastSentChangeCount else {
            return false
        }
        lastSentChangeCount = changeCount
        return true
    }

    public mutating func nextRevisionIfShouldSend(
        changeCount: Int,
        syncEnabled: Bool,
        activity: ClientActivity
    ) -> UInt64? {
        guard shouldSend(changeCount: changeCount, syncEnabled: syncEnabled, activity: activity) else {
            return nil
        }
        let revision = nextRevision
        nextRevision = nextRevision == UInt64.max ? 1 : nextRevision + 1
        return revision
    }
}

public struct ClipboardPushGate: Equatable, Sendable {
    public static let rememberedRequests = 16

    private var recentRequestIDs: [UUID] = []

    public init() {}

    public mutating func decide(requestID: UUID, authority: FileWriteAuthority) -> ClipboardPushResult {
        guard case .interactive = authority else {
            return .viewOnly
        }
        guard !recentRequestIDs.contains(requestID) else {
            return .duplicate
        }
        recentRequestIDs.append(requestID)
        if recentRequestIDs.count > Self.rememberedRequests {
            recentRequestIDs.removeFirst()
        }
        return .applied
    }

    public mutating func reset() {
        recentRequestIDs.removeAll(keepingCapacity: false)
    }
}

public enum ClientClipboardReceiveDecision: Equatable, Sendable {
    case apply(revision: UInt64, text: String)
    case dropPrivacyLocked
    case dropInactive
    case dropSyncDisabled
    case dropStaleGeneration
    case dropStaleRevision
}

public struct ClientClipboardPolicy: Equatable, Sendable {
    public let isClipboardSyncEnabled: Bool
    public let isConnected: Bool
    public let isEffectiveInputEnabled: Bool
    public let isSceneActive: Bool
    public let isPrivacyLocked: Bool

    public init(
        isClipboardSyncEnabled: Bool,
        isConnected: Bool,
        isEffectiveInputEnabled: Bool,
        isSceneActive: Bool,
        isPrivacyLocked: Bool
    ) {
        self.isClipboardSyncEnabled = isClipboardSyncEnabled
        self.isConnected = isConnected
        self.isEffectiveInputEnabled = isEffectiveInputEnabled
        self.isSceneActive = isSceneActive
        self.isPrivacyLocked = isPrivacyLocked
    }

    public var effectiveActivity: ClientActivity {
        if isPrivacyLocked {
            return .privacyLocked
        }
        return isSceneActive ? .foreground : .background
    }

    public var canReceiveHostClipboard: Bool {
        isConnected && isClipboardSyncEnabled && effectiveActivity == .foreground
    }

    public var canPushClientClipboard: Bool {
        isConnected && isEffectiveInputEnabled && effectiveActivity == .foreground
    }

    public func receiveHostClipboard(
        generation: UInt64,
        revision: UInt64,
        text: String,
        expectedGeneration: UInt64,
        lastAppliedRevision: UInt64
    ) -> ClientClipboardReceiveDecision {
        if isPrivacyLocked {
            return .dropPrivacyLocked
        }
        if !isConnected || !isSceneActive {
            return .dropInactive
        }
        if !isClipboardSyncEnabled {
            return .dropSyncDisabled
        }
        if expectedGeneration == 0 || generation != expectedGeneration {
            return .dropStaleGeneration
        }
        if revision == 0 || revision <= lastAppliedRevision {
            return .dropStaleRevision
        }
        return .apply(revision: revision, text: text)
    }
}

public enum DictationChunker {
    public static func stripLineBreaks(_ text: String) -> String {
        let filtered = text.unicodeScalars.filter { scalar in
            scalar != "\r"
                && scalar != "\n"
                && scalar != "\u{0085}"
                && scalar != "\u{2028}"
                && scalar != "\u{2029}"
        }
        return String(String.UnicodeScalarView(filtered))
    }

    public static func chunks(_ text: String, maxBytes: Int = InputEvent.maxDictatedBytes) -> [String] {
        guard maxBytes > 0 else {
            return []
        }
        let cleaned = stripLineBreaks(text)
        guard !cleaned.isEmpty else {
            return []
        }
        var accumulator = ChunkAccumulator(maxBytes: maxBytes)
        for character in cleaned {
            let textPiece = String(character)
            let pieceBytes = textPiece.utf8.count
            if pieceBytes <= maxBytes {
                accumulator.append(textPiece, byteCount: pieceBytes)
            } else {
                for scalar in character.unicodeScalars {
                    let scalarPiece = String(scalar)
                    let scalarBytes = scalarPiece.utf8.count
                    guard scalarBytes <= maxBytes else {
                        continue
                    }
                    accumulator.append(scalarPiece, byteCount: scalarBytes)
                }
            }
        }
        return accumulator.finish()
    }

    private struct ChunkAccumulator {
        let maxBytes: Int
        var current = ""
        var currentBytes = 0
        var chunks: [String] = []

        mutating func append(_ piece: String, byteCount: Int) {
            if currentBytes + byteCount > maxBytes, !current.isEmpty {
                chunks.append(current)
                current = ""
                currentBytes = 0
            }
            current.append(piece)
            currentBytes += byteCount
        }

        mutating func finish() -> [String] {
            if !current.isEmpty {
                chunks.append(current)
            }
            return chunks
        }
    }
}
