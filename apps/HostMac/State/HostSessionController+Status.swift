import CoreProtocol
import RateControl

extension HostSessionController {
    func readHostStatus() async -> HostResourceSnapshot? {
        guard isHosting else {
            return nil
        }
        return await power.readStatus()
    }

    func readPipelineLatency() async -> PipelineLatencySnapshot {
        await captureCoordinator.pipelineLatencySnapshot
    }
}
