import AccessibilityReader
import CoreProtocol
import Foundation
import InputEngine
import NetworkAdapters

struct HostTextFocusState {
    var sessionID: UUID?
    var watch: FocusWatch?
    var watchTask: Task<Void, Never>?
    var watchedProcessID: Int32?
    var readTask: Task<Void, Never>?
    var isReadWanted = false
    var field: FocusedTextField?
    var syntheticSecureFieldNumber: UInt32?
    var fieldNumber: UInt32 = 0
    var sent: TextFocus?
    var hasSent = false

    var secureInputReads = 0
    var silentReads = 0
    var silentRetry: Task<Void, Never>?

    static let readDelay: Duration = .milliseconds(80)
    static let silentWaits: [Duration] = [.milliseconds(300), .seconds(1), .seconds(3)]
    static let mostSecureInputReads = 3

    mutating func number(of next: FocusedTextField) -> UInt32 {
        syntheticSecureFieldNumber = nil
        if field?.isSame(as: next) != true {
            fieldNumber &+= 1
        }
        field = next
        return fieldNumber
    }

    mutating func syntheticSecureNumber() -> UInt32 {
        field = nil
        if let existing = syntheticSecureFieldNumber {
            return existing
        }
        fieldNumber &+= 1
        syntheticSecureFieldNumber = fieldNumber
        return fieldNumber
    }

    mutating func clearField() {
        field = nil
        syntheticSecureFieldNumber = nil
    }

    mutating func stop() {
        watch?.stop()
        watchTask?.cancel()
        readTask?.cancel()
        silentRetry?.cancel()
        self = Self(
            sessionID: sessionID,
            field: field,
            syntheticSecureFieldNumber: syntheticSecureFieldNumber,
            fieldNumber: fieldNumber,
            sent: sent,
            hasSent: hasSent
        )
    }
}

extension HostSessionController {
    private static let ownProcessID = ProcessInfo.processInfo.processIdentifier

    static func makeAccessibilityReader(
        _ services: HostProductivityServices,
        _ enableBonjour: Bool
    ) -> AccessibilityReader {
        AccessibilityReader(
            port: services.accessibilityPort ?? SystemAccessibilityPort(),
            focusPort: services.textFocusPort ?? (enableBonjour ? SystemAccessibilityPort() : nil)
        )
    }

    func followTextFocus(sessionID: UUID, on host: HostSessionArbiter) async {
        guard await host.negotiatedFeatures(for: sessionID)?.contains(.textEntry) == true,
              productivity.frontmostAppSessionID == sessionID
        else {
            return
        }
        if productivity.textFocus.sessionID != sessionID {
            productivity.textFocus.stop()
            productivity.textFocus = HostTextFocusState(sessionID: sessionID)
        }
        let processID = frontmostAppObserver.frontmostProcessID
        if productivity.textFocus.watchedProcessID != processID {
            productivity.textFocus.stop()
            productivity.textFocus.watchedProcessID = processID
            productivity.textFocus.watchTask = Task { [weak self] in
                await self?.watchTextFocus(of: processID, sessionID: sessionID, on: host)
            }
        }
        textFocusMayHaveChanged(sessionID: sessionID, on: host)
    }

    func textFocusMayHaveChanged(sessionID: UUID, on host: HostSessionArbiter) {
        let canRead = productivity.textFocus.watchedProcessID != nil || productivity.textFocus.sessionID == sessionID
        guard canRead, activeSessionID == sessionID else {
            return
        }
        productivity.textFocus.isReadWanted = true
        guard productivity.textFocus.readTask == nil else {
            return
        }
        productivity.textFocus.readTask = Task { [weak self] in
            while let self, productivity.textFocus.isReadWanted {
                guard await (try? Task.sleep(for: HostTextFocusState.readDelay)) != nil else {
                    return
                }
                productivity.textFocus.isReadWanted = false
                await publishTextFocus(sessionID: sessionID, on: host)
                guard !Task.isCancelled else {
                    return
                }
            }
            self?.productivity.textFocus.readTask = nil
        }
    }

    private func watchTextFocus(of processID: Int32?, sessionID: UUID, on host: HostSessionArbiter) async {
        guard let processID, processID != Self.ownProcessID else {
            return
        }
        let watch = await accessibilityReader.watchFocus(of: processID) { [weak self] in
            Task { @MainActor [weak self] in
                self?.textFocusMayHaveChanged(sessionID: sessionID, on: host)
            }
        }
        guard !Task.isCancelled, productivity.textFocus.watchedProcessID == processID else {
            watch?.stop()
            return
        }
        productivity.textFocus.watch = watch
        textFocusMayHaveChanged(sessionID: sessionID, on: host)
    }

    private func publishTextFocus(sessionID: UUID, on host: HostSessionArbiter) async {
        let features = await host.negotiatedFeatures(for: sessionID)
        let supportsPasswordFocus = features?.contains(.passwordTextFocus) == true
        let isUnlockedSecureInput = !power.powerControlPort.isScreenLockedForInput()
            && power.powerControlPort.isSecureEventInputEnabled()
        let reading: TextFocusReading?
        if let processID = productivity.textFocus.watchedProcessID {
            let isTerminal = ShortcutPreset.forFrontmostApp(
                frontmostAppObserver.frontmostBundleID.flatMap { try? FrontmostAppBundleID($0) }
            ) == .terminal
            reading = processID == Self.ownProcessID
                ? TextFocusReading.noField
                : await accessibilityReader.textFocus(in: processID, isTerminal: isTerminal)
        } else if supportsPasswordFocus {
            reading = .noField
        } else {
            return
        }
        let surface = await inputEngine.currentSurfaceState
        if reading == nil || surface.isChanging {
            if supportsPasswordFocus, !surface.isChanging, manualInputBlock == nil, isUnlockedSecureInput {
                guard !Task.isCancelled, activeSessionID == sessionID, activeSessionWelcomeSent else {
                    return
                }
                await publishInputBlockIfChanged(sessionID: sessionID, on: host)
                await send(synthesizedSecureTextFocus(on: surface), sessionID: sessionID, on: host)
                return
            }
            if let processID = productivity.textFocus.watchedProcessID {
                await waitForAnswer(of: processID, sessionID: sessionID, on: host)
            }
            return
        }
        guard let reading else {
            return
        }
        productivity.textFocus.silentReads = 0
        productivity.textFocus.silentRetry?.cancel()
        guard !Task.isCancelled, activeSessionID == sessionID, activeSessionWelcomeSent else {
            return
        }
        await publishInputBlockIfChanged(sessionID: sessionID, on: host)
        if supportsPasswordFocus {
            let focus = manualInputBlock == nil
                ? report(
                    reading,
                    on: surface,
                    supportsPasswordFocus: true,
                    isUnlockedSecureInput: isUnlockedSecureInput
                )
                : nil
            await send(focus, sessionID: sessionID, on: host)
        } else {
            waitForSecureInput(after: reading)
            let focus = currentInputBlock == nil
                ? report(reading, on: surface, supportsPasswordFocus: false, isUnlockedSecureInput: false)
                : nil
            await send(focus, sessionID: sessionID, on: host)
        }
    }

    private func waitForAnswer(of processID: Int32, sessionID: UUID, on host: HostSessionArbiter) async {
        guard !Task.isCancelled else {
            return
        }
        let silentReads = productivity.textFocus.silentReads
        if silentReads < HostTextFocusState.silentWaits.count {
            productivity.textFocus.silentReads += 1
            productivity.textFocus.silentRetry?.cancel()
            productivity.textFocus.silentRetry = Task { [weak self] in
                guard await (try? Task.sleep(for: HostTextFocusState.silentWaits[silentReads])) != nil else {
                    return
                }
                self?.textFocusMayHaveChanged(sessionID: sessionID, on: host)
            }
        }
        if let field = productivity.textFocus.field, field.processID != processID {
            productivity.textFocus.clearField()
            await send(nil, sessionID: sessionID, on: host)
        }
    }

    private func send(_ focus: TextFocus?, sessionID: UUID, on host: HostSessionArbiter) async {
        guard !Task.isCancelled, activeSessionID == sessionID,
              !productivity.textFocus.hasSent || productivity.textFocus.sent != focus
        else {
            return
        }
        productivity.textFocus.sent = focus
        productivity.textFocus.hasSent = true
        await sendControl(.textFocus(focus), sessionID: sessionID, on: host)
    }

    private func report(
        _ reading: TextFocusReading,
        on surface: InputSurfaceState,
        supportsPasswordFocus: Bool,
        isUnlockedSecureInput: Bool
    ) -> TextFocus? {
        switch reading {
        case let .password(field):
            guard supportsPasswordFocus else {
                productivity.textFocus.clearField()
                return nil
            }
            guard let cursor = cursorIfVisible(for: field, on: surface) else {
                return nil
            }
            return TextFocus(
                field: productivity.textFocus.number(of: field),
                isOneLine: true,
                hasSelection: field.hasSelection,
                isPassword: true,
                cursor: cursor.place
            )
        case let .field(field):
            guard let cursor = cursorIfVisible(for: field, on: surface) else {
                return nil
            }
            if supportsPasswordFocus, isUnlockedSecureInput {
                guard canSynthesizeSecureTextFocus else {
                    productivity.textFocus.clearField()
                    return nil
                }
                return TextFocus(
                    field: productivity.textFocus.syntheticSecureNumber(),
                    isOneLine: true,
                    hasSelection: false,
                    isPassword: true,
                    cursor: cursor.place
                )
            }
            return TextFocus(
                field: productivity.textFocus.number(of: field),
                isOneLine: field.isOneLine,
                hasSelection: field.hasSelection,
                cursor: cursor.place
            )
        case .noField:
            if supportsPasswordFocus, isUnlockedSecureInput {
                return synthesizedSecureTextFocus(on: surface)
            }
            productivity.textFocus.clearField()
            return nil
        }
    }

    private var canSynthesizeSecureTextFocus: Bool {
        !surfaceState.isCaptureSuppressedByUserStop
            && !isScreenRecordingUnavailable
            && screenRecordingChecker.isScreenRecordingGranted()
            && hasReadySurface
    }

    private func synthesizedSecureTextFocus(on surface: InputSurfaceState) -> TextFocus? {
        guard canSynthesizeSecureTextFocus else {
            productivity.textFocus.clearField()
            return nil
        }
        if case let .ready(geometry) = surface, case .window = geometry {
            guard let processID = productivity.textFocus.watchedProcessID,
                  geometry.shows(windowOf: processID, at: nil)
            else {
                productivity.textFocus.clearField()
                return nil
            }
        }
        return TextFocus(
            field: productivity.textFocus.syntheticSecureNumber(),
            isOneLine: true,
            hasSelection: false,
            isPassword: true,
            cursor: nil
        )
    }

    private func cursorIfVisible(
        for field: FocusedTextField,
        on surface: InputSurfaceState
    ) -> (place: TextCursorPlace?, visible: Bool)? {
        var cursor: TextCursorPlace?
        if case let .ready(geometry) = surface {
            guard geometry.shows(windowOf: field.processID, at: field.window?.frame),
                  (field.frame ?? field.place).map(geometry.shows) ?? true
            else {
                return nil
            }
            cursor = field.place.flatMap(geometry.cursorPlace)
        }
        return (cursor, true)
    }

    private func waitForSecureInput(after reading: TextFocusReading) {
        let isLate = switch currentInputBlock {
        case nil: reading.isPassword
        case .passwordField: !reading.isPassword
        case .screenLocked, .sharingStopped, .accessibilityMissing, .screenRecordingMissing, .viewOnly: false
        }
        guard isLate else {
            productivity.textFocus.secureInputReads = 0
            return
        }
        if productivity.textFocus.secureInputReads < HostTextFocusState.mostSecureInputReads {
            productivity.textFocus.secureInputReads += 1
            productivity.textFocus.isReadWanted = true
        }
    }
}

private extension InputSurfaceState {
    var isChanging: Bool {
        if case .changing = self { true } else { false }
    }
}

extension InputEvent {
    var canMoveTextFocus: Bool {
        switch self {
        case .pointerButton(_, isDown: false, _, _), .key(_, isDown: true, _, _), .typedText, .dictatedText,
             .systemAction:
            true
        case let .device(input):
            input.step == .lift
        case .pointerButton, .key, .pointerMove, .scroll, .contentZoom:
            false
        }
    }
}
