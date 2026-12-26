import CoreGraphics

extension WindowPort {
    func write(
        _ frame: CGRect,
        to window: WindowState,
        of processID: Int32
    ) throws(WindowFailure) -> CGRect {
        let wasEnhanced = (try? isEnhanced(processID)) ?? false
        if wasEnhanced {
            try? setEnhanced(false, of: processID)
        }
        defer {
            if wasEnhanced {
                try? setEnhanced(true, of: processID)
            }
        }
        let element = window.element
        if window.canResize {
            try applied(to: element) { () throws(WindowFailure) in try setSize(frame.size, of: element) }
        }
        try applied(to: element) { () throws(WindowFailure) in try setPosition(frame.origin, of: element) }
        var current = try state(of: element).frame
        if window.canResize, !current.size.isNear(frame.size) {
            try applied(to: element) { () throws(WindowFailure) in try setSize(frame.size, of: element) }
            current = try state(of: element).frame
        }
        return current
    }

    private func applied(
        to element: AccessibilityElement,
        _ change: () throws(WindowFailure) -> Void
    ) throws(WindowFailure) {
        do {
            try change()
        } catch .noAnswer {
            _ = try state(of: element)
        } catch {
            throw error
        }
    }
}
