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

enum ProbeField: Hashable {
    case plain
    case secure
}

@MainActor
@Observable
final class LiveMac: ProbeMac {
    var typed = ""
    var hidden = ""
    var focusedField: ProbeField?
    var step = ""
    var sawKeyboardAssistant = false
    private(set) var wantedField: ProbeField?
    private(set) var focusRequests = 0
    private(set) var isInterrupted = false
    private(set) var question: ProbePart?
    let permittedGamepad: ProbeDeviceKind?
    @ObservationIgnored private var answer: CheckedContinuation<String, Never>?
    @ObservationIgnored private var needsWindow = false
    @ObservationIgnored private var prompt: Process?
    @ObservationIgnored private let sound = NSSound(named: "Glass")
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
        guard let page = URL(
            string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility"
        ) else { return }
        NSWorkspace.shared.open(page)
    }

    var layout: String {
        guard let source = TISCopyCurrentKeyboardLayoutInputSource()?.takeRetainedValue(),
              let name = TISGetInputSourceProperty(source, kTISPropertyInputSourceID)
        else { return "unknown layout" }
        return Unmanaged<CFString>.fromOpaque(name).takeUnretainedValue() as String
    }

    func look() -> ProbeSurroundings {
        let frontApp = NSWorkspace.shared.frontmostApplication?.bundleIdentifier ?? "none"
        let hasCursor = focusedField == wantedField
        if frontApp == ProbeSurroundings.keyboardAssistant { sawKeyboardAssistant = true }
        isInterrupted = needsWindow && !NSApp.isActive
        if NSApp.isActive, !hasCursor { focusRequests += 1 }
        return ProbeSurroundings(
            isLocked: isLocked,
            isDisplayDark: isDisplayDark,
            ownerOfPasswordField: ownerOfPasswordField,
            frontApp: frontApp,
            isProbeInFront: NSApp.isActive,
            hasCursor: hasCursor
        )
    }

    private var ownerOfPasswordField: String? {
        guard IsSecureEventInputEnabled() else { return nil }
        let session = CGSessionCopyCurrentDictionary() as? [String: Any]
        guard let process = session?["kCGSSessionSecureInputPID"] as? Int32 else { return "another app" }
        return NSRunningApplication(processIdentifier: process)?.localizedName ?? "the process \(process)"
    }

    func getReady(for part: ProbePart) {
        step = part.readyStep
        needsWindow = true
        NSApp.activate()
        wantedField = part.row == .darkDisplay ? .plain : nil
    }

    func begin(_ part: ProbePart) {
        step = part.step
        needsWindow = !part.row.leavesTheWindow
        switch part.row {
        case .lockScreen, .passwordManager:
            break
        case .systemPrompt:
            openPasswordPrompt()
        case .darkDisplay:
            start("/usr/bin/pmset", ["displaysleepnow"])
        case .ownGamepad, .permittedGamepad:
            NSApp.activate()
            wantedField = nil
        default:
            NSApp.activate()
            wantedField = part.row == .secureField ? .secure : .plain
        }
    }

    func finish() {
        step = ""
        isInterrupted = false
        needsWindow = false
        wantedField = nil
        prompt?.terminate()
        prompt = nil
    }

    private func openPasswordPrompt() {
        let words = "Do not type your password. Wait for the sound, count the dots, then click Cancel."
        let script = "do shell script \"true\" with prompt \"\(words)\" with administrator privileges"
        prompt = start("/usr/bin/osascript", ["-e", script, Bundle.main.bundlePath])
    }

    @discardableResult
    private func start(_ tool: String, _ arguments: [String]) -> Process? {
        let process = Process()
        process.executableURL = URL(filePath: tool)
        process.arguments = arguments
        process.standardError = FileHandle.nullDevice
        return (try? process.run()) == nil ? nil : process
    }

    func playSound() {
        sound?.stop()
        sound?.play()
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

    func startSecondProcess(_ path: ProbePath) async -> (any ProbeSecondProcess)? {
        guard let executable = Bundle.main.executableURL else { return nil }
        return await SecondProcess(executable: executable, arguments: [ProbeHolder.flag, path.rawValue])
    }

    func keyAfterTheStop() async -> String {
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

    func ask(_ part: ProbePart) async -> String {
        await withCheckedContinuation { continuation in
            answer = continuation
            question = part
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
        let device = path == .virtual ? await LiveDevice(.keyboard) : nil
        guard path == .event || device != nil else { exit(1) }
        FileHandle.standardOutput.write(Data("\(SecondProcess.readyWord)\n".utf8))
        guard await Task.detached(operation: { readLine() }).value == SecondProcess.pressWord else { exit(1) }
        if let device {
            guard await (try? device.send(ProbeKey.letterA.downReport)) != nil else { exit(1) }
        } else {
            CGEvent(keyboardEventSource: nil, virtualKey: CGKeyCode(kVK_ANSI_A), keyDown: true)?
                .post(tap: .cghidEventTap)
        }
        try? await Task.sleep(for: .seconds(1))
        kill(getpid(), SIGKILL)
    }
}
