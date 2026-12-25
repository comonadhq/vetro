import CoreProtocol
import UIKit

extension IndirectPointerCaptureUIView {
    func moveSimulatorFingers(_ touches: [UITouch], phase: UITouch.Phase) {
        switch phase {
        case .began: store.simulatorFingersBegan(fingers(from: touches))
        case .ended: store.simulatorFingersEnded(fingers(from: touches))
        case .cancelled: store.liftDeviceTouches()
        default: store.simulatorFingersMoved(fingers(from: touches))
        }
    }

    func ignoreSimulatorFingers(_ touches: [UITouch]) {
        store.ignoreSimulatorFingers(fingers(from: touches))
    }

    private func fingers(from touches: [UITouch]) -> [SimulatorFingerEngine.Finger] {
        makeDirectSamples(from: touches).map { sample in
            let place = mappedPointerCoordinates(for: sample.location).location
            return SimulatorFingerEngine.Finger(
                id: sample.id,
                place: sample.location,
                point: TouchPoint(x: Float(place.x), y: Float(place.y))
            )
        }
    }
}
