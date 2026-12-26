import CoreProtocol
import Foundation

public enum CaptureError: Error, Equatable, Sendable {
    case screenRecordingPermissionDenied
    case noDisplaysAvailable
    case displayNotFound(UInt32)
    case windowNotFound(UInt32)
    case staleWindowCatalog
    case surfaceRevisionExhausted
    case invalidDimensions(width: Int, height: Int)
    case invalidFrameRate(Int)
    case invalidBitrate(Int)
    case encoderSetupFailed(Int32)
    case encodingFailed(Int32)
    case encoderInvalidated
    case userStopped
    case hiddenProcessNotListed(Int32)
    case streamFailed(String)
    case protocolViolation(ProtocolError)
}
