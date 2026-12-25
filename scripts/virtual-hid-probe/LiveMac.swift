import AppKit
@preconcurrency import Carbon.HIToolbox
import CoreHID
import GameController
import IOKit.hid
import Observation
import Security

final class SilentDelegate: HIDVirtualDeviceDelegate {
    func hidVirtualDevice(
        _: HIDVirtualDevice,
        receivedSetReportRequestOfType _: HIDReportType,
        id _: HIDReportID?,
        data _: Data
    ) async throws {}

    func hidVirtualDevice(
        _: HIDVirtualDevice,
        receivedGetReportRequestOfType _: HIDReportType,
        id _: HIDReportID?,
        maxSize: Int
    ) async throws -> Data {
        Data(count: maxSize)
    }
}

@MainActor
final class LiveDevice: ProbeDevice {
    private let kind: ProbeDeviceKind
    private var device: HIDVirtualDevice?

    init?(_ kind: ProbeDeviceKind) async {
        let properties = HIDVirtualDevice.Properties(
            descriptor: kind.descriptor,
            vendorID: kind.vendorID,
            productID: kind.productID,
            transport: .virtual,
            product: kind.product,
            extraProperties: kind == .keyboard ? ["AppleVendorSupported": kCFBooleanTrue] : nil
        )
        guard let device = HIDVirtualDevice(properties: properties) else { return nil }
        self.kind = kind
        self.device = device
        await device.activate(delegate: SilentDelegate())
    }

    func send(_ report: Data) async throws {
        try await device?.dispatchInputReport(data: report, timestamp: .now)
    }

    func close() async -> Bool {
        device = nil
        for _ in 0 ..< 20 {
            if !Self.isListed(kind.product) { return true }
            try? await Task.sleep(for: .milliseconds(100))
        }
        return false
    }

    static func isListed(_ product: String) -> Bool {
        var iterator: io_iterator_t = 0
        guard IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching("IOHIDDevice"), &iterator) ==
            KERN_SUCCESS
        else { return false }
        defer { IOObjectRelease(iterator) }
        while case let service = IOIteratorNext(iterator), service != 0 {
            defer { IOObjectRelease(service) }
            let key = kIOHIDProductKey as CFString
            let name = IORegistryEntryCreateCFProperty(service, key, kCFAllocatorDefault, 0)?.takeRetainedValue()
            if name as? String == product { return true }
        }
        return false
    }
}

struct ProbeQuestion: Equatable {
    let row: ProbeRow
    let path: ProbePath
}

enum ProbeField: Hashable {
    case plain
    case secure
}

@MainActor
@Observable
final class LiveMac: ProbeMac {
    var typed = ""
    var hidden = ""
    var field: ProbeField?
    var step = ""
    private(set) var question: ProbeQuestion?
    let permittedGamepad: ProbeDeviceKind?
    @ObservationIgnored private var answer: CheckedContinuation<String, Never>?
    @ObservationIgnored private var functionChanges = 0
    @ObservationIgnored private var gameKeys = 0
    @ObservationIgnored private var gameMoves = 0
    @ObservationIgnored private var gamepadPresses = 0
    @ObservationIgnored private var isGamepadSeen = false

    init(permittedGamepad: ProbeDeviceKind?) {
        self.permittedGamepad = permittedGamepad
        watchInput()
    }

    var hasEntitlement: Bool {
        guard let task = SecTaskCreateFromSelf(nil) else { return false }
        let key = "com.apple.developer.hid.virtual.device" as CFString
        return SecTaskCopyValueForEntitlement(task, key, nil) as? Bool == true
    }

    var canPostEvents: Bool {
        AXIsProcessTrustedWithOptions(allApplications() as CFDictionary)
    }

    func askForAccessibility() {
        var options = allApplications()
        options["AXTrustedCheckOptionPrompt"] = true
        _ = AXIsProcessTrustedWithOptions(options as CFDictionary)
    }

    var layout: String {
        guard let source = TISCopyCurrentKeyboardLayoutInputSource()?.takeRetainedValue(),
              let name = TISGetInputSourceProperty(source, kTISPropertyInputSourceID)
        else { return "unknown layout" }
        return Unmanaged<CFString>.fromOpaque(name).takeUnretainedValue() as String
    }

    var conditions: String {
        let words = [
            "CGSSessionScreenIsLocked \(isLocked)",
            "IsSecureEventInputEnabled \(IsSecureEventInputEnabled())",
            "CGDisplayIsAsleep \(isDisplayDark)",
            "probe in front \(NSApp.isActive)"
        ]
        return words.joined(separator: ", ")
    }

    func prepare(_ row: ProbeRow, _ path: ProbePath) async -> String? {
        let part = (row.paths.firstIndex(of: path) ?? 0) + 1
        step = "Row \(row.rawValue), part \(part) of \(row.paths.count), \(path.rawValue). \(row.instruction)"
        field = nil
        await pause(.milliseconds(200))
        switch row {
        case .lockScreen:
            return await isReached { self.isLocked } ? nil : "The Mac did not lock in 60 seconds."
        case .darkDisplay:
            field = .plain
            guard await isReached({ self.isDisplayDark }) else { return "The display did not go dark in 60 seconds." }
            return isLocked ? "The Mac locked itself. Set a longer password delay, then click Run again." : nil
        case .systemPrompt, .passwordManager:
            await pause(.seconds(15))
        default:
            NSApp.activate()
            field = row == .secureField ? .secure : .plain
            await pause(.seconds(1))
        }
        return nil
    }

    func obstacle(for row: ProbeRow) async -> String? {
        switch row {
        case .lockScreen:
            return isLocked ? nil : "the Mac was not locked"
        case .darkDisplay:
            guard isDisplayDark else { return "the display was on" }
            return NSApp.isActive ? nil : "another window had the keyboard"
        case .systemPrompt, .passwordManager:
            return nil
        default:
            return await hasKeyboard(in: row) ? nil : "another window took the keyboard"
        }
    }

    private func hasKeyboard(in row: ProbeRow) async -> Bool {
        guard !NSApp.isActive else { return true }
        step = "Finish or close the other window, then click the probe window. You have 60 seconds."
        for _ in 0 ..< 60 where !NSApp.isActive {
            await pause(.seconds(1))
        }
        field = nil
        await pause(.milliseconds(200))
        field = row == .secureField ? .secure : .plain
        await pause(.milliseconds(500))
        return NSApp.isActive
    }

    func open(_ kind: ProbeDeviceKind) async -> (any ProbeDevice)? {
        await LiveDevice(kind)
    }

    func post(_ key: ProbeKey, isDown: Bool) {
        let source = CGEventSource(stateID: .hidSystemState)
        switch key {
        case .letterA:
            CGEvent(keyboardEventSource: source, virtualKey: CGKeyCode(kVK_ANSI_A), keyDown: isDown)?
                .post(tap: .cghidEventTap)
        case .globe:
            let event = CGEvent(keyboardEventSource: source, virtualKey: CGKeyCode(kVK_Function), keyDown: isDown)
            event?.type = .flagsChanged
            event?.flags = isDown ? .maskSecondaryFn : []
            event?.post(tap: .cghidEventTap)
        }
    }

    func postMove() {
        guard let place = CGEvent(source: nil)?.location else { return }
        let next = CGPoint(x: place.x + 4, y: place.y)
        CGEvent(mouseEventSource: nil, mouseType: .mouseMoved, mouseCursorPosition: next, mouseButton: .left)?
            .post(tap: .cghidEventTap)
    }

    func stopProcessWithKeyDown(_ path: ProbePath) async -> String {
        guard let executable = Bundle.main.executableURL else { return "no second process" }
        let holder = Process()
        holder.executableURL = executable
        holder.arguments = [ProbeHolder.flag, path.rawValue]
        guard (try? holder.run()) != nil else { return "no second process" }
        while holder.isRunning {
            await pause(.milliseconds(100))
        }
        guard holder.terminationReason == .uncaughtSignal else { return "the second process sent no key" }
        await pause(.seconds(1))
        let key = CGKeyCode(kVK_ANSI_A)
        let isDown = [CGEventSourceStateID.hidSystemState, .combinedSessionState]
            .contains { CGEventSource.keyState($0, key: key) }
        let isDeviceListed = LiveDevice.isListed(ProbeDeviceKind.keyboard.product)
        post(.letterA, isDown: false)
        return (isDown ? "the key stayed down" : "macOS released the key") +
            (isDeviceListed ? ", the device stayed" : "")
    }

    func takeSight(of row: ProbeRow) -> ProbeSight {
        defer { clear() }
        switch row {
        case .textField, .secondLayout, .stoppedProcess, .darkDisplay: return .typed(typed)
        case .secureField: return .typed(hidden)
        case .globeKey: return .counted("\(functionChanges) changes of the Globe key")
        case .gameInput: return .counted("\(gameKeys) key presses, \(gameMoves) mouse moves")
        case .ownGamepad:
            return .counted(isGamepadSeen ? "connected, \(gamepadPresses) presses" : "not connected")
        case .permittedGamepad:
            return .counted(isGamepadSeen ? "connected" : "not connected")
        case .lockScreen, .systemPrompt, .passwordManager: return .nothingToSee
        }
    }

    func ask(_ row: ProbeRow, _ path: ProbePath) async -> String {
        await withCheckedContinuation { continuation in
            answer = continuation
            question = ProbeQuestion(row: row, path: path)
        }
    }

    func reply(_ text: String) {
        question = nil
        answer?.resume(returning: text)
        answer = nil
    }

    func pause(_ duration: Duration) async {
        try? await Task.sleep(for: duration)
    }

    private func allApplications() -> [String: Any] {
        guard let target = systemConstant("kAXTrustedCheckOptionTargetBundleIdentifier"),
              let everyApp = systemConstant("kAXTrustedCheckTargetAllApplications")
        else { return [:] }
        return [target as String: everyApp]
    }

    private func systemConstant(_ name: String) -> CFString? {
        let everyImage = UnsafeMutableRawPointer(bitPattern: -2)
        return dlsym(everyImage, name)?.assumingMemoryBound(to: CFString.self).pointee
    }

    private var isDisplayDark: Bool {
        CGDisplayIsAsleep(CGMainDisplayID()) != 0
    }

    private var isLocked: Bool {
        let session = CGSessionCopyCurrentDictionary() as? [String: Any]
        return session?["CGSSessionScreenIsLocked"] as? Bool ?? false
    }

    private func isReached(_ condition: () -> Bool) async -> Bool {
        for _ in 0 ..< 60 {
            if condition() {
                await pause(.seconds(3))
                return true
            }
            await pause(.seconds(1))
        }
        return false
    }

    private func clear() {
        typed = ""
        hidden = ""
        functionChanges = 0
        gameKeys = 0
        gameMoves = 0
        gamepadPresses = 0
        isGamepadSeen = false
    }
}

extension LiveMac {
    private func watchInput() {
        NSEvent.addLocalMonitorForEvents(matching: .flagsChanged) { [weak self] event in
            if event.keyCode == UInt16(kVK_Function) {
                MainActor.assumeIsolated { self?.functionChanges += 1 }
            }
            return event
        }
        observe(.GCKeyboardDidConnect) { $0.watchKeyboard() }
        observe(.GCMouseDidConnect) { $0.watchMouse() }
        observe(.GCControllerDidConnect) { $0.watchGamepad() }
        watchKeyboard()
        watchMouse()
    }

    private func observe(_ name: Notification.Name, _ action: @escaping @MainActor (LiveMac) -> Void) {
        NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                if let self { action(self) }
            }
        }
    }

    private func watchKeyboard() {
        GCKeyboard.coalesced?.keyboardInput?.keyChangedHandler = { [weak self] _, _, _, isPressed in
            MainActor.assumeIsolated {
                if isPressed { self?.gameKeys += 1 }
            }
        }
    }

    private func watchMouse() {
        for mouse in GCMouse.mice() {
            mouse.mouseInput?.mouseMovedHandler = { [weak self] _, _, _ in
                MainActor.assumeIsolated { self?.gameMoves += 1 }
            }
        }
    }

    private func watchGamepad() {
        for controller in GCController.controllers() {
            isGamepadSeen = true
            controller.extendedGamepad?.buttonA.pressedChangedHandler = { [weak self] _, _, isPressed in
                MainActor.assumeIsolated {
                    if isPressed { self?.gamepadPresses += 1 }
                }
            }
        }
    }
}

@MainActor
enum ProbeHolder {
    static let flag = "--stop-with-key-down"

    static func run(_ path: ProbePath) async {
        switch path {
        case .event:
            guard getppid() != 1 else { exit(1) }
            CGEvent(keyboardEventSource: nil, virtualKey: CGKeyCode(kVK_ANSI_A), keyDown: true)?
                .post(tap: .cghidEventTap)
            try? await Task.sleep(for: .seconds(1))
            kill(getpid(), SIGKILL)
        case .virtual:
            guard let device = await LiveDevice(.keyboard) else { exit(1) }
            try? await Task.sleep(for: .seconds(2))
            guard getppid() != 1 else { exit(1) }
            try? await device.send(ProbeKey.letterA.downReport)
            try? await Task.sleep(for: .seconds(1))
            kill(getpid(), SIGKILL)
        }
    }
}
