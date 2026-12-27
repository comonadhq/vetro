#if os(macOS)
    import AppKit
    import CoreGraphics
    import CoreProtocol

    public enum MagnifyEventSPI {
        private static let eventTypeField = CGEventField(rawValue: 55)
        private static let gestureSubtypeField = CGEventField(rawValue: 110)
        private static let magnificationDeltaField = CGEventField(rawValue: 113)
        private static let gesturePhaseField = CGEventField(rawValue: 132)

        private static let gestureEventTypeValue: Int64 = 29
        private static let zoomGestureSubtypeValue: Int64 = 8

        public static func makeMagnifyEvent(
            source: CGEventSource?,
            phase: ContentZoomPhase,
            magnificationDelta: Double
        ) -> CGEvent? {
            guard magnificationDelta.isFinite,
                  let eventTypeField,
                  let gestureSubtypeField,
                  let magnificationDeltaField,
                  let gesturePhaseField,
                  let event = CGEvent(source: source)
            else {
                return nil
            }
            event.setIntegerValueField(eventTypeField, value: gestureEventTypeValue)
            event.setIntegerValueField(gestureSubtypeField, value: zoomGestureSubtypeValue)
            event.setDoubleValueField(magnificationDeltaField, value: magnificationDelta)
            event.setIntegerValueField(gesturePhaseField, value: cgGesturePhase(for: phase))
            guard let nsEvent = NSEvent(cgEvent: event),
                  nsEvent.type == .magnify,
                  nsEvent.phase == nsEventPhase(for: phase)
            else {
                return nil
            }
            return event
        }

        public static func cgGesturePhase(for phase: ContentZoomPhase) -> Int64 {
            switch phase {
            case .began:
                Int64(CGScrollPhase.began.rawValue)
            case .changed:
                Int64(CGScrollPhase.changed.rawValue)
            case .ended:
                Int64(CGScrollPhase.ended.rawValue)
            case .cancelled:
                Int64(CGScrollPhase.cancelled.rawValue)
            }
        }

        public static func nsEventPhase(for phase: ContentZoomPhase) -> NSEvent.Phase {
            switch phase {
            case .began:
                .began
            case .changed:
                .changed
            case .ended:
                .ended
            case .cancelled:
                .cancelled
            }
        }
    }

    extension CGEventInjector {
        func postMagnifyEvent(
            source: CGEventSource,
            phase: ContentZoomPhase,
            magnificationDelta: Double
        ) throws(InputEngineError) {
            guard let event = MagnifyEventSPI.makeMagnifyEvent(
                source: source,
                phase: phase,
                magnificationDelta: magnificationDelta
            ) else {
                throw .eventCreationFailed("magnify SPI unavailable")
            }
            event.post(tap: .cghidEventTap)
        }
    }
#endif
