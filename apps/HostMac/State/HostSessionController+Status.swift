import CoreProtocol

extension HostSessionController {
    func readHostStatus() async -> HostResourceSnapshot? {
        guard isHosting else {
            return nil
        }
        return await power.readStatus()
    }
}
