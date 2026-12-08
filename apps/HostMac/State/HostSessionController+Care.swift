import CoreProtocol
import Foundation
import NetworkAdapters

extension HostSessionController {
    func handleCareControlMessage(
        _ message: ControlMessage,
        sessionID: UUID,
        on host: HostSessionArbiter
    ) async -> Bool {
        switch message {
        case let .listCareApps(requestID):
            await sendCareResult(
                try? CareActionResult(
                    requestID: requestID,
                    previewID: nil,
                    action: .listApps,
                    status: .refusedNotReady
                ),
                sessionID: sessionID,
                on: host
            )
            return true
        case let .requestCarePreview(requestID, target):
            let action: CareActionKind = switch target {
            case .cleanup: .cleanupPreview
            case .uninstall: .uninstallPreview
            }
            await sendCareResult(
                try? CareActionResult(
                    requestID: requestID,
                    previewID: nil,
                    action: action,
                    status: .refusedNotReady
                ),
                sessionID: sessionID,
                on: host
            )
            return true
        case let .confirmCarePreview(requestID, previewID):
            await sendCareResult(
                try? CareActionResult(
                    requestID: requestID,
                    previewID: previewID,
                    action: .cleanupConfirm,
                    status: .refusedNotReady
                ),
                sessionID: sessionID,
                on: host
            )
            return true
        case let .cancelCarePreview(requestID, previewID):
            await sendCareResult(
                try? CareActionResult(
                    requestID: requestID,
                    previewID: previewID,
                    action: .cleanupCancel,
                    status: .refusedNotReady
                ),
                sessionID: sessionID,
                on: host
            )
            return true
        default:
            return false
        }
    }

    func sendCareResult(
        _ result: CareActionResult?,
        sessionID: UUID,
        on host: HostSessionArbiter
    ) async {
        guard let result,
              let payload = try? ControlMessage.careActionResult(result).encode(),
              let frame = try? WireFrame(channel: .control, payload: payload)
        else {
            return
        }
        try? await host.sendFrame(frame, forSession: sessionID)
    }
}
