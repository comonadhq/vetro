public extension AccessibilityReader {
    nonisolated func immediateTextFocus(in processID: Int32, isTerminal: Bool) -> TextFocusReading? {
        guard let focusPort else { return nil }
        do {
            return try TextFocusRules.reading(
                of: focusPort.focusedElement(of: processID),
                in: processID,
                isTerminal: isTerminal
            )
        } catch .noAnswer {
            return nil
        } catch {
            return .noField
        }
    }

    func textFocus(in processID: Int32, isTerminal: Bool) -> TextFocusReading? {
        immediateTextFocus(in: processID, isTerminal: isTerminal)
    }

    func watchFocus(of processID: Int32, onChange: @escaping @Sendable () -> Void) async -> FocusWatch? {
        for wait in Self.watchWaits {
            guard await (try? Task.sleep(for: wait)) != nil else {
                return nil
            }
            do {
                return try focusPort?.watchFocus(of: processID, onChange: onChange)
            } catch .noAnswer {
                continue
            } catch {
                return nil
            }
        }
        return nil
    }

    private static let watchWaits: [Duration] = [.zero, .milliseconds(300), .seconds(1), .seconds(3)]
}
