import CoreProtocol
import CryptoNoise
import Foundation

enum ShortRequestMode: Sendable {
    case power
    case status
    case words

    var wireMode: HandshakeWireMode {
        switch self {
        case .power: .powerAction
        case .status: .status
        case .words: .wordLine
        }
    }

    var clientTag: Data {
        switch self {
        case .power: HandshakeConfirmation.powerActionClientTag
        case .status: HandshakeConfirmation.statusClientTag
        case .words: HandshakeConfirmation.wordLineClientTag
        }
    }

    var readyTag: Data {
        switch self {
        case .power: HandshakeConfirmation.powerActionReadyTag
        case .status: HandshakeConfirmation.statusReadyTag
        case .words: HandshakeConfirmation.wordLineReadyTag
        }
    }

    var readyPrefix: String {
        switch self {
        case .power: HandshakeConfirmation.powerActionReadyPrefix
        case .status: HandshakeConfirmation.statusReadyPrefix
        case .words: HandshakeConfirmation.wordLineReadyPrefix
        }
    }

    var maxNoiseMessage1Bytes: Int {
        switch self {
        case .power: HandshakeClientMessage.maxPowerActionNoiseMessage1Bytes
        case .status: HandshakeClientMessage.maxStatusNoiseMessage1Bytes
        case .words: HandshakeClientMessage.maxWordLineNoiseMessage1Bytes
        }
    }

    func wireHeader(noiseMessage1: Data) -> HandshakeClientMessage {
        switch self {
        case .power: .powerAction(noiseMessage1: noiseMessage1)
        case .status: .status(noiseMessage1: noiseMessage1)
        case .words: .wordLine(noiseMessage1: noiseMessage1)
        }
    }
}

enum ShortRequest: Equatable, Sendable {
    case power(requestID: UUID, PowerActionKind)
    case status(requestID: UUID)

    init?(_ message: ControlMessage) {
        switch message {
        case let .lockMac(requestID): self = .power(requestID: requestID, .lock)
        case let .sleepMac(requestID): self = .power(requestID: requestID, .sleep)
        case let .hostStatus(.ask(requestID)): self = .status(requestID: requestID)
        default: return nil
        }
    }

    var mode: ShortRequestMode {
        switch self {
        case .power: .power
        case .status: .status
        }
    }

    var message: ControlMessage {
        switch self {
        case let .power(requestID, .lock): .lockMac(requestID: requestID)
        case let .power(requestID, .sleep): .sleepMac(requestID: requestID)
        case let .status(requestID): .hostStatus(.ask(requestID: requestID))
        }
    }
}

extension ControlMessage {
    init(controlFrameBytes bytes: Data) throws(NetworkAdapterError) {
        do throws(ProtocolError) {
            let frame = try WireFrame.decode(bytes)
            guard frame.channel == .control else {
                throw .invalidState(expected: "control", actual: "\(frame.channel)")
            }
            self = try Self.decode(frame.payload)
        } catch {
            throw .protocolViolation(error)
        }
    }

    func controlFrameBytes() throws(NetworkAdapterError) -> Data {
        do throws(ProtocolError) {
            return try WireFrame(channel: .control, payload: encode()).encode()
        } catch {
            throw .protocolViolation(error)
        }
    }

    func powerActionResult(
        requestID: UUID,
        action: PowerActionKind
    ) throws(NetworkAdapterError) -> PowerActionResult {
        guard case let .powerActionResult(result) = self, result.requestID == requestID, result.action == action else {
            throw .protocolViolation(.invalidState(expected: "powerActionResult", actual: "otherControl"))
        }
        return result
    }
}
