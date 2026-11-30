import Foundation

public enum SessionPhase: Equatable, Sendable {
    case awaitingHandshake
    case active(peerID: String, inputEnabled: Bool, activeDisplayID: UInt32?)
    case closed(reason: String)

    public var label: String {
        switch self {
        case .awaitingHandshake:
            "awaitingHandshake"
        case .active:
            "active"
        case .closed:
            "closed"
        }
    }
}

public enum SessionAction: Equatable, Sendable {
    case acceptControl(ControlMessage)
    case acceptInput(InputEvent)
    case acceptMediaFrame(ChannelKind)
    case terminate(reason: String)
}

public struct SessionStateMachine: Equatable, Sendable {
    public private(set) var phase: SessionPhase

    public init() {
        phase = .awaitingHandshake
    }

    public mutating func completeHandshake(
        peerID: String,
        inputEnabled: Bool,
        initialDisplayID: UInt32? = nil
    ) throws(ProtocolError) {
        guard phase == .awaitingHandshake else {
            throw .invalidState(expected: "awaitingHandshake", actual: phase.label)
        }
        phase = .active(peerID: peerID, inputEnabled: inputEnabled, activeDisplayID: initialDisplayID)
    }

    public mutating func setInputEnabled(_ enabled: Bool) throws(ProtocolError) {
        guard case let .active(peerID, _, activeDisplayID) = phase else {
            throw .invalidState(expected: "active", actual: phase.label)
        }
        phase = .active(peerID: peerID, inputEnabled: enabled, activeDisplayID: activeDisplayID)
    }

    public mutating func close(reason: String) {
        phase = .closed(reason: reason)
    }

    public mutating func handleIncomingFrame(_ frame: WireFrame) throws(ProtocolError) -> SessionAction {
        guard case let .active(peerID, inputEnabled, activeDisplayID) = phase else {
            throw .invalidState(expected: "active", actual: phase.label)
        }

        switch frame.channel {
        case .control:
            let message = try ControlMessage.decode(frame.payload)
            return try applyControl(message, peerID: peerID, inputEnabled: inputEnabled, displayID: activeDisplayID)
        case .input:
            guard inputEnabled else {
                throw .inputDisabledByHost
            }
            let event = try InputEvent.decode(frame.payload)
            return .acceptInput(event)
        case .video, .audio, .bulk:
            return .acceptMediaFrame(frame.channel)
        }
    }

    private mutating func applyControl(
        _ message: ControlMessage,
        peerID: String,
        inputEnabled: Bool,
        displayID: UInt32?
    ) throws(ProtocolError) -> SessionAction {
        switch message {
        case let .hello(version, _, _):
            guard version == ControlMessage.currentProtocolVersion else {
                throw .unsupportedProtocolVersion(version)
            }
            return .acceptControl(message)
        case let .selectDisplay(nextDisplayID):
            phase = .active(peerID: peerID, inputEnabled: inputEnabled, activeDisplayID: nextDisplayID)
            return .acceptControl(message)
        case let .setInputEnabled(nextEnabled):
            phase = .active(peerID: peerID, inputEnabled: nextEnabled, activeDisplayID: displayID)
            return .acceptControl(message)
        case let .revokeSession(reason):
            phase = .closed(reason: reason)
            return .terminate(reason: reason)
        case .welcome, .focusWindow, .requestKeyframe, .ping, .pong, .clipboardText:
            return .acceptControl(message)
        }
    }
}
