import Foundation

final class SilentRelay: @unchecked Sendable {
    private let queue = DispatchQueue(label: "uk.co.comonad.vetro.test.silent-relay")
    private var phoneSide: LoopbackUDPSocket?
    private var macSide: LoopbackUDPSocket?
    private var phonePort: UInt16?
    private var isSilent = false
    private let admitsOnePhone: Bool

    init(admitsOnePhone: Bool = false) {
        self.admitsOnePhone = admitsOnePhone
    }

    func start(to macPort: UInt16) throws -> UInt16 {
        try queue.sync {
            let toPhone = try LoopbackUDPSocket(queue: queue) { [weak self] data, phonePort in
                guard let self, !isSilent, !admitsOnePhone || [nil, phonePort].contains(self.phonePort) else {
                    return
                }
                self.phonePort = phonePort
                macSide?.send(data, toPort: macPort)
            }
            phoneSide = toPhone
            macSide = try LoopbackUDPSocket(queue: queue) { [weak self] data, _ in
                guard let self, !isSilent, let phonePort else {
                    return
                }
                phoneSide?.send(data, toPort: phonePort)
            }
            return toPhone.port
        }
    }

    func goSilent() {
        queue.sync { isSilent = true }
    }

    func stop() {
        queue.sync {
            phoneSide?.close()
            macSide?.close()
            phoneSide = nil
            macSide = nil
        }
    }
}
