import Foundation

public enum AlertRoute: Equatable, Sendable {
    case ready
    case notInThisBuild
    case noAccount
}

public protocol ApprovalAlertSending: Sendable {
    @MainActor var route: AlertRoute { get }

    func send(_ alert: SealedAlert) async -> Bool
    func remove(recordID: UUID) async
}

public struct NoAlertSender: ApprovalAlertSending {
    public let route = AlertRoute.notInThisBuild

    public init() {}

    public func send(_: SealedAlert) async -> Bool {
        false
    }

    public func remove(recordID _: UUID) async {}
}

public enum AlertPermission: Equatable, Sendable {
    case allowed
    case denied
    case unavailable
}

public protocol ApprovalAlertReceiving: Sendable {
    @MainActor var route: AlertRoute { get }

    func turnOn(addresses: [Data]) async -> AlertPermission
    func turnOff() async
}

public struct NoAlertReceiver: ApprovalAlertReceiving {
    public let route = AlertRoute.notInThisBuild

    public init() {}

    public func turnOn(addresses _: [Data]) async -> AlertPermission {
        .denied
    }

    public func turnOff() async {}
}
