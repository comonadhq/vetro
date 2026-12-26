#if os(macOS)
    import CoreGraphics
    import CoreProtocol

    extension CGEventInjector {
        private static let penDevice: Int64 = 0
        private static let penPointer: Int64 = 0
        private static let penKind: Int64 = 1
        private static let stylusVendorType: Int64 = 0x0802
        private static let penAbilities: Int64 = 0x05C7
        private static let tabletStepsPerPoint = 32.0

        func postPen(_ action: PenAction, modifiers: KeyModifiers) throws(InputEngineError) {
            guard let event = try Self.makePenEvent(source: requireEventSource(), action, modifiers: modifiers) else {
                throw .eventCreationFailed("failed to construct pen CGEvent")
            }
            event.post(tap: .cghidEventTap)
        }

        static func makePenEvent(source: CGEventSource?, _ action: PenAction, modifiers: KeyModifiers) -> CGEvent? {
            switch action {
            case let .enter(point):
                makeProximityEvent(source: source, isEntering: true, at: point)
            case let .leave(point):
                makeProximityEvent(source: source, isEntering: false, at: point)
            case let .hover(point):
                makePointEvent(source: source, type: .mouseMoved, at: point, modifiers: modifiers)
            case let .down(point, clickCount):
                makePointEvent(
                    source: source,
                    type: .leftMouseDown,
                    at: point,
                    modifiers: modifiers,
                    clickCount: clickCount
                )
            case let .drag(point):
                makePointEvent(source: source, type: .leftMouseDragged, at: point, modifiers: modifiers)
            case let .up(point, clickCount):
                makePointEvent(
                    source: source,
                    type: .leftMouseUp,
                    at: point,
                    modifiers: modifiers,
                    clickCount: clickCount
                )
            }
        }

        private static func makePointEvent(
            source: CGEventSource?,
            type: CGEventType,
            at point: PenPoint,
            modifiers: KeyModifiers,
            clickCount: Int? = nil
        ) -> CGEvent? {
            let event = makeMouseEvent(
                source: source,
                type: type,
                button: .left,
                point: GlobalPointerPoint(x: point.x, y: point.y),
                modifiers: modifiers,
                clickCount: clickCount
            )
            event.map { stamp(point, on: $0) }
            return event
        }

        private static func stamp(_ point: PenPoint, on event: CGEvent) {
            event.setIntegerValueField(.mouseEventSubtype, value: Int64(CGEventMouseSubtype.tabletPoint.rawValue))
            event.setDoubleValueField(.mouseEventPressure, value: 0)
            event.setDoubleValueField(.tabletEventPointPressure, value: point.pressure)
            event.setDoubleValueField(.tabletEventTiltX, value: point.tiltX)
            event.setDoubleValueField(.tabletEventTiltY, value: point.tiltY)
            event.setIntegerValueField(.tabletEventPointButtons, value: point.pressure > 0 ? 1 : 0)
            event.setIntegerValueField(.tabletEventPointX, value: Int64(point.x * tabletStepsPerPoint))
            event.setIntegerValueField(.tabletEventPointY, value: Int64(point.y * tabletStepsPerPoint))
            event.setIntegerValueField(.tabletEventDeviceID, value: penDevice)
        }

        private static func makeProximityEvent(
            source: CGEventSource?,
            isEntering: Bool,
            at point: PenPoint
        ) -> CGEvent? {
            guard let event = CGEvent(source: source) else {
                return nil
            }
            event.type = .tabletProximity
            event.location = CGPoint(x: point.x, y: point.y)
            event.setIntegerValueField(.tabletProximityEventDeviceID, value: penDevice)
            event.setIntegerValueField(.tabletProximityEventPointerID, value: penPointer)
            event.setIntegerValueField(.tabletProximityEventPointerType, value: penKind)
            event.setIntegerValueField(.tabletProximityEventVendorPointerType, value: stylusVendorType)
            event.setIntegerValueField(.tabletProximityEventVendorUniqueID, value: 1)
            event.setIntegerValueField(.tabletProximityEventCapabilityMask, value: penAbilities)
            event.setIntegerValueField(.tabletProximityEventEnterProximity, value: isEntering ? 1 : 0)
            return event
        }
    }
#endif
