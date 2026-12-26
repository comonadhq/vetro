import UIKit

struct DropTap {
    let touch: ObjectIdentifier
    let place: CGPoint
    let start: TimeInterval

    func isTap(at place: CGPoint, time: TimeInterval) -> Bool {
        time - start <= TrackpadGestureEngine.singleTapMaxDurationSeconds
            && TrackpadGestureEngine.distance(from: self.place, to: place) <= TrackpadGestureEngine.tapMaxDriftPoints
    }
}

extension IndirectPointerCaptureUIView {
    func meetsHeldButton(_ owned: [TouchOwner?: [UITouch]], at timestamp: TimeInterval) -> Bool {
        let fingers = owned[.simulatorFingers] ?? []
        let tools = fingers + (owned[.pencil] ?? [])
        guard !tools.isEmpty,
              store.dragLock != .none || store.buttonsTaken(from: .pictureTool).contains(.left)
        else {
            return false
        }
        let isAlone = tools.count == 1 && store.productivity.deviceTouches.simulatorFingers.mode == .idle
        store.productivity.deviceTouches.owners.drop([.pencil])
        if !fingers.isEmpty {
            ignoreSimulatorFingers(fingers)
        }
        guard store.dragLock == .locked, isAlone, let tap = tools.first else {
            dropTap = nil
            if !store.asksForTheDropFirst() {
                store.dropLockedItem()
            }
            return true
        }
        dropTap = DropTap(touch: ObjectIdentifier(tap), place: tap.location(in: self), start: timestamp)
        return true
    }

    func followDropTap(_ touches: [UITouch], at timestamp: TimeInterval, phase: UITouch.Phase) {
        guard let tap = dropTap, let touch = touches.first(where: { ObjectIdentifier($0) == tap.touch }) else {
            return
        }
        let isTap = phase != .cancelled && tap.isTap(at: touch.location(in: self), time: timestamp)
        guard phase == .ended || !isTap else {
            return
        }
        dropTap = nil
        if isTap {
            store.dropLockedItem()
        } else if phase != .cancelled {
            store.asksForTheDropFirst()
        }
    }
}
