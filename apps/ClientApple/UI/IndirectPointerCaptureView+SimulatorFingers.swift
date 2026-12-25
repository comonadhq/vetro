import CoreProtocol
import UIKit

extension IndirectPointerCaptureUIView {
    func takesSimulatorFingers(_ touches: [UITouch], phase: UITouch.Phase) -> Bool {
        guard store.usesSimulatorFingers, !store.hasOtherPictureTouch else {
            return false
        }
        guard !touches.isEmpty else {
            return true
        }
        switch phase {
        case .began:
            store.simulatorFingersBegan(fingers(from: touches))
        case .ended:
            store.simulatorFingersEnded(fingers(from: touches))
            removeDirectIdentifiers(for: touches)
        case .cancelled:
            store.liftDeviceTouches()
            removeDirectIdentifiers(for: touches)
        default:
            store.simulatorFingersMoved(fingers(from: touches))
        }
        return true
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
