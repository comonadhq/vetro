import QuartzCore
import UIKit

enum PictureToolPreference {
    private static let key = "uk.co.comonad.vetro.client.pictureTool"

    static func load(from defaults: UserDefaults?) -> PictureTool? {
        defaults?.string(forKey: key).flatMap(PictureTool.init(rawValue:))
    }

    static func save(_ tool: PictureTool?, to defaults: UserDefaults?) {
        defaults?.set(tool?.rawValue, forKey: key)
    }
}

extension WorkspaceStore {
    var pictureTool: PictureTool? {
        drawsWithPencil ? .pencil : usesSimulatorFingers ? .simulatorFingers : nil
    }

    var isPencilDown: Bool {
        productivity.deviceTouches.owners.hasPencil
    }

    var isPencilInUse: Bool {
        let touches = productivity.deviceTouches
        return drawsWithPencil &&
            (isPencilDown || screenState.pencilSurface != nil || touches.pencil.engine.mode != .away
                || CACurrentMediaTime() - touches.pencil.lastUse < PencilTouches.restSeconds)
    }

    var isPictureTouched: Bool {
        [TouchOwner.picture, .simulatorFingers, .pencil].contains(where: hasTouch)
    }

    func hasTouch(of owner: TouchOwner) -> Bool {
        productivity.deviceTouches.owners.has(owner)
    }

    func setPictureTool(_ tool: PictureTool, isOn: Bool) {
        guard isOn != (productivity.devices.pictureTool == tool) else {
            return
        }
        if isOn {
            endGamepad()
        }
        releaseHeldTouches()
        choosePictureTool(isOn ? tool : nil)
        if isOn {
            noteUse(of: .mode(tool.mode))
        }
    }

    func choosePictureTool(_ tool: PictureTool?) {
        endPencilOffer()
        productivity.devices.pictureTool = tool
        PictureToolPreference.save(tool, to: productivityConfig.toolbarDefaults)
    }

    func startTouch(_ touch: UITouch, on surface: TouchSurface) -> TouchOwner? {
        if touch.type == .pencil, surface == .picture {
            offerPencil()
        }
        return startTouch(ObjectIdentifier(touch), isPencil: touch.type == .pencil, on: surface)
    }

    func startTouch(_ touch: some Hashable, isPencil: Bool, on surface: TouchSurface) -> TouchOwner? {
        productivity.deviceTouches.owners.start(
            touch,
            isPencil: isPencil,
            on: surface,
            with: pictureTool,
            isPencilInUse: isPencilInUse
        )
    }

    func owner(of touch: UITouch) -> TouchOwner? {
        productivity.deviceTouches.owners.owner(of: ObjectIdentifier(touch))
    }

    @discardableResult
    func endTouch(_ touch: UITouch) -> TouchOwner? {
        endTouch(ObjectIdentifier(touch))
    }

    @discardableResult
    func endTouch(_ touch: some Hashable) -> TouchOwner? {
        let ended = productivity.deviceTouches.owners.end(touch)
        if ended.isPencil {
            productivity.deviceTouches.pencil.lastUse = CACurrentMediaTime()
        }
        return ended.owner
    }

    func surfaceWentAway(_ surface: TouchSurface) {
        pencilHovers(isNear: false, on: surface)
        if productivity.deviceTouches.owners.forget(surface) {
            releaseHeldTouches()
        }
        if (surface == .picture && physicalPointerTracker.surface == .picture)
            || (surface == .trackpad && physicalPointerTracker.surface == .trackpad) {
            enqueueCancelIndirectPointerButtons()
        }
    }

    func pencilHovers(isNear: Bool, on surface: TouchSurface) {
        let isKnown = screenState.pencilSurface == surface
        guard isKnown != isNear else {
            return
        }
        screenState.pencilSurface = isNear ? surface : nil
        productivity.deviceTouches.pencil.lastUse = CACurrentMediaTime()
        if isNear, surface == .picture {
            pausePictureMotion()
        }
    }

    var isPalmOnControls: Bool {
        productivity.deviceTouches.owners.hasOnlyPalms(on: .controls)
    }

    func runUnlessPalm(_ action: () -> Void) {
        if !isPalmOnControls {
            action()
        }
    }
}
