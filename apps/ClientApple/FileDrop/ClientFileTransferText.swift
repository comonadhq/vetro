import CoreProtocol
import Foundation

extension UnsentFileReason {
    var message: LocalizedStringResource {
        switch self {
        case .unreadable:
            "Vetro cannot read this file, or the file is empty. Choose another file."
        case .badName:
            "The Mac cannot use this file name. Give the file a shorter name with no special characters."
        case .macTakesLess:
            "Vetro on this Mac takes files of up to 100 MB. Update Vetro on the Mac, then send this again."
        case let .macNeedsSpace(missingBytes):
            "The Mac needs \(CleanupCopy.bytes(missingBytes)) more free space. Use Free Up Space, then send this again."
        }
    }
}

extension ClientFileTransferProgress {
    func summaryText(macName: String) -> LocalizedStringResource? {
        switch self {
        case .idle:
            nil
        case let .preparing(name):
            "Preparing \(name) for \(macName)…"
        case let .loading(name, fraction):
            "Getting \(name) from Photos (\(Int(fraction * 100))%)"
        case let .sending(sending):
            sending.summaryText(macName: macName)
        case let .verifying(_, name):
            "Verifying \(name) on \(macName)…"
        case let .saved(name):
            "Saved \(name) to Downloads on \(macName)"
        case let .unconfirmed(name):
            "\(name) sent to \(macName). Check Downloads on that Mac."
        case let .failed(name, failure):
            "\(name) for \(macName): \(Self.failureMessage(failure))"
        case let .unsent(name, reason):
            "\(name) for \(macName): \(reason.message)"
        }
    }

    static func failureMessage(_ failure: FileTransferFailure) -> LocalizedStringResource {
        switch failure {
        case .cancelledByClient: "Cancelled"
        case .viewOnly: ControlRefusal.text
        case .tooLarge: "The file is larger than 2 GB. Choose a smaller file."
        case .integrity: "The file arrived damaged. Send it again."
        case .storage: "The Mac could not save the file. Check its free space."
        case .protocolViolation: "The Mac did not accept the file. Send it again."
        case .disconnected: "The connection ended. Connect, then send the file again."
        case .busy: "Another file is on its way. Wait for it, or cancel it in This Mac."
        case .creditTimeout: "The Mac did not answer in time. Send the file again."
        case .screenLocked: "The Mac is locked. Unlock it, then send this again."
        }
    }
}

private extension ClientFileSending {
    func summaryText(macName: String) -> LocalizedStringResource {
        let percent = totalBytes > 0 ? Int(Double(sentBytes) / Double(totalBytes) * 100) : 0
        guard let time = speed?.timeText(for: totalBytes - min(totalBytes, sentBytes)) else {
            return "Sending \(fileName) to \(macName) (\(percent)%)"
        }
        return "Sending \(fileName) to \(macName) (\(percent)% of \(CleanupCopy.bytes(totalBytes))). \(time)"
    }
}

extension TransferSpeed {
    func timeText(for bytes: UInt64) -> LocalizedStringResource? {
        let minutes = seconds(for: bytes) / 60
        switch self {
        case .atMost:
            return minutes >= 1 ? "At least \(Self.time(Int(minutes))) on this connection" : nil
        case .measured:
            return minutes > 1 ? "About \(Self.time(Int(minutes.rounded(.up)))) left" : "Less than a minute left"
        }
    }

    private static func time(_ minutes: Int) -> String {
        Duration.seconds(minutes * 60).formatted(.units(allowed: [.hours, .minutes], width: .abbreviated))
    }
}
