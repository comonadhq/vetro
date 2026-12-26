#!/bin/sh
set -eu

SECONDS_SHOWN=0
IS_CRASH_TEST=0

while [ "$#" -gt 0 ]; do
  case "$1" in
    --cover)
      SECONDS_SHOWN=10
      if [ "$#" -ge 2 ]; then
        case "$2" in
          ''|*[!0-9]*) ;;
          *)
            SECONDS_SHOWN="$2"
            shift
            ;;
        esac
      fi
      shift
      ;;
    --crash)
      IS_CRASH_TEST=1
      shift
      ;;
    --help|-h)
      cat <<'USAGE'
Usage: scripts/probe-dark-screen.sh [--cover [seconds] [--crash]]

Probe for "Hide this Mac's screen during a Session" (#167).
With no option, it reads the displays and changes nothing.

Options:
  --cover [seconds]  Show a black window on each display for 3 to 20 seconds (10 with no number).
                     At the same time, capture each display with and without the window.
                     Press a key to take the window away. A click also does it, but the app below gets the click.
                     Control-Command-Q locks the Mac and leaves the window.
                     Terminal needs Screen Recording and Input Monitoring in System Settings.
  --crash            With --cover: stop the window process with SIGKILL after 3 seconds.
USAGE
      exit 0
      ;;
    *)
      echo "Unknown argument: $1" >&2
      exit 2
      ;;
  esac
done

if [ "$IS_CRASH_TEST" -eq 1 ] && [ "$SECONDS_SHOWN" -eq 0 ]; then
  echo "--crash requires --cover" >&2
  exit 2
fi
if [ "$SECONDS_SHOWN" -ne 0 ]; then
  if [ "$SECONDS_SHOWN" -lt 3 ]; then
    SECONDS_SHOWN=3
  elif [ "$SECONDS_SHOWN" -gt 20 ]; then
    SECONDS_SHOWN=20
  fi
fi

WORK_DIR=$(mktemp -d "${TMPDIR:-/tmp}/vetro-dark-screen.XXXXXX")
cleanup() {
  rm -rf "$WORK_DIR"
}
trap cleanup EXIT

cat <<'SWIFT' > "$WORK_DIR/DarkScreenProbe.swift"
import AppKit
import CoreMedia
import ScreenCaptureKit
import Synchronization

@main
enum DarkScreenProbe {
    static let coverLevel = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.assistiveTechHighWindow)) + 1)

    @MainActor
    static func main() async {
        let words = CommandLine.arguments.dropFirst()
        if words.first == "--window" {
            runWindowProcess(seconds: Double(words.dropFirst().first ?? "") ?? 3)
        }
        printDisplays()
        guard words.first == "--cover", let seconds = words.dropFirst().first.flatMap(Double.init) else {
            print("Nothing changed. Use --cover to show the black window.")
            return
        }
        do {
            try await showAndMeasure(seconds: seconds, crashes: words.contains("--crash"))
        } catch {
            print("error: \(error)")
        }
    }

    private static func hasPermissions() -> Bool {
        let canRecord = CGPreflightScreenCaptureAccess() || CGRequestScreenCaptureAccess()
        let canListen = CGPreflightListenEventAccess() || CGRequestListenEventAccess()
        if !canRecord || !canListen {
            print("Terminal needs these permissions in System Settings, Privacy and Security:"
                + (canRecord ? "" : " Screen Recording.") + (canListen ? "" : " Input Monitoring."))
            print("Permit them, quit Terminal, open it again and start this script again. No window showed.")
        }
        return canRecord && canListen
    }

    @MainActor
    private static func printDisplays() {
        print("macOS \(ProcessInfo.processInfo.operatingSystemVersionString), cover level \(coverLevel.rawValue)")
        for screen in NSScreen.screens {
            let number = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? CGDirectDisplayID ?? 0
            print("display \(number): \(screen.localizedName) \(Int(screen.frame.width))x\(Int(screen.frame.height))"
                + " builtin=\(CGDisplayIsBuiltin(number) != 0) mirror=\(CGDisplayIsInMirrorSet(number) != 0)")
        }
    }

    @MainActor
    private static func runWindowProcess(seconds: Double) -> Never {
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        let windows = NSScreen.screens.map { screen in
            let window = NSWindow(contentRect: screen.frame, styleMask: .borderless, backing: .buffered, defer: false)
            window.backgroundColor = .black
            window.isOpaque = true
            window.ignoresMouseEvents = true
            window.level = coverLevel
            window.collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary, .ignoresCycle]
            window.setFrame(screen.frame, display: true)
            window.orderFrontRegardless()
            return window
        }
        FileHandle.standardInput.readabilityHandler = { handle in
            if handle.availableData.isEmpty {
                exit(0)
            }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds + 6) { exit(0) }
        withExtendedLifetime(windows) { app.run() }
        exit(0)
    }

    @MainActor
    private static func showAndMeasure(seconds: Double, crashes: Bool) async throws {
        guard hasPermissions() else {
            exit(3)
        }
        let before = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
        for display in before.displays {
            let picture = try await Meter.measure(SCContentFilter(display: display, excludingWindows: []))
            print("before   display \(display.displayID): \(picture)")
        }
        let window = Process()
        window.executableURL = URL(fileURLWithPath: CommandLine.arguments[0])
        window.arguments = ["--window", String(seconds)]
        let input = Pipe()
        window.standardInput = input
        let (ends, end) = AsyncStream<Void>.makeStream()
        window.terminationHandler = { _ in
            print("window process ended at \(time())")
            end.finish()
        }
        try window.run()
        defer {
            if window.isRunning {
                window.terminate()
            }
        }
        let touch = LocalTouch { window.terminate() }
        touch.start()
        try await Task.sleep(for: .milliseconds(700))
        let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
        let cover = content.applications.filter { $0.processID == window.processIdentifier }
        print("cover process \(window.processIdentifier) in the list: \(!cover.isEmpty)")
        for display in content.displays {
            let hidden = SCContentFilter(display: display, excludingApplications: cover, exceptingWindows: [])
            print("without  display \(display.displayID): \(try await Meter.measure(hidden)) (expected: as before)")
            let shown = SCContentFilter(display: display, excludingWindows: [])
            print("with     display \(display.displayID): \(try await Meter.measure(shown)) (expected: near 0)")
        }
        if crashes {
            try await Task.sleep(for: .seconds(3))
            try await killAndMeasure(window)
        } else {
            let end = ContinuousClock.now + .seconds(seconds)
            while window.isRunning, ContinuousClock.now < end {
                try await Task.sleep(for: .milliseconds(100))
            }
        }
        if window.isRunning {
            window.terminate()
        }
        for await _ in ends {}
        print("local touches: \(touch.lines)")
    }

    @MainActor
    private static func killAndMeasure(_ window: Process) async throws {
        guard window.isRunning, isOnScreen(window.processIdentifier) else {
            print("not tested: the window was already gone")
            return
        }
        let start = ContinuousClock.now
        kill(window.processIdentifier, SIGKILL)
        while isOnScreen(window.processIdentifier), ContinuousClock.now - start < .seconds(5) {
            try await Task.sleep(for: .milliseconds(20))
        }
        let duration = (ContinuousClock.now - start).formatted(.units(allowed: [.milliseconds], width: .abbreviated))
        print("SIGKILL sent. The window was gone after \(duration). It must be less than 1 second.")
    }

    private static func isOnScreen(_ process: pid_t) -> Bool {
        let windows = CGWindowListCopyWindowInfo(.optionOnScreenOnly, kCGNullWindowID) as? [[String: Any]] ?? []
        return windows.contains { $0[kCGWindowOwnerPID as String] as? pid_t == process }
    }

    private static func time() -> String {
        Date().formatted(date: .omitted, time: .standard)
    }
}

final class LocalTouch: Sendable {
    private let state = Mutex<[String]>([])
    private let onTouch: @Sendable () -> Void

    init(onTouch: @escaping @Sendable () -> Void) {
        self.onTouch = onTouch
    }

    var lines: [String] {
        state.withLock { $0 }
    }

    func start() {
        Thread.detachNewThread { [self] in
            let kinds = [CGEventType.keyDown, .leftMouseDown, .rightMouseDown]
            let tap = CGEvent.tapCreate(
                tap: .cgSessionEventTap,
                place: .tailAppendEventTap,
                options: .listenOnly,
                eventsOfInterest: kinds.reduce(0) { $0 | (1 << CGEventMask($1.rawValue)) },
                callback: { _, type, event, info in
                    if let info {
                        Unmanaged<LocalTouch>.fromOpaque(info).takeUnretainedValue().note(type, event)
                    }
                    return Unmanaged.passUnretained(event)
                },
                userInfo: Unmanaged.passRetained(self).toOpaque()
            )
            guard let tap else {
                state.withLock { $0.append("macOS gave no permission to listen for keys") }
                return
            }
            CFRunLoopAddSource(CFRunLoopGetCurrent(), CFMachPortCreateRunLoopSource(nil, tap, 0), .commonModes)
            CFRunLoopRun()
        }
    }

    private func note(_ type: CGEventType, _ event: CGEvent) {
        let source = event.getIntegerValueField(.eventSourceUnixProcessID)
        let locksTheMac = type == .keyDown && event.flags.isSuperset(of: [.maskControl, .maskCommand])
        state.withLock { $0.append("type \(type.rawValue) from process \(source)") }
        if source == 0, !locksTheMac {
            onTouch()
        }
    }
}

final class Meter: NSObject, SCStreamOutput, Sendable {
    private struct Sum {
        var frames = 0
        var light = 0.0
    }

    private let sum = Mutex(Sum())

    @MainActor
    static func measure(_ filter: SCContentFilter) async throws -> String {
        let settings = SCStreamConfiguration()
        settings.width = 320
        settings.height = 180
        settings.pixelFormat = kCVPixelFormatType_32BGRA
        settings.minimumFrameInterval = CMTime(value: 1, timescale: 60)
        let meter = Meter()
        let stream = SCStream(filter: filter, configuration: settings, delegate: nil)
        try stream.addStreamOutput(meter, type: .screen, sampleHandlerQueue: DispatchQueue(label: "meter"))
        try await stream.startCapture()
        try await Task.sleep(for: .seconds(1))
        try await stream.stopCapture()
        return meter.sum.withLock { sum in
            sum.frames == 0
                ? "no frame"
                : "light \(Int(sum.light / Double(sum.frames))) of 255, \(sum.frames) frames in 1 s"
        }
    }

    func stream(_: SCStream, didOutputSampleBuffer sample: CMSampleBuffer, of _: SCStreamOutputType) {
        guard let buffer = sample.imageBuffer else {
            return
        }
        CVPixelBufferLockBaseAddress(buffer, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(buffer, .readOnly) }
        guard let base = CVPixelBufferGetBaseAddress(buffer) else {
            return
        }
        let row = CVPixelBufferGetBytesPerRow(buffer)
        let height = CVPixelBufferGetHeight(buffer)
        let width = CVPixelBufferGetWidth(buffer)
        var light = 0
        for y in stride(from: 0, to: height, by: 8) {
            for x in stride(from: 0, to: width, by: 8) {
                let pixel = base.advanced(by: y * row + x * 4).assumingMemoryBound(to: UInt8.self)
                light += (Int(pixel[0]) + Int(pixel[1]) * 2 + Int(pixel[2])) / 4
            }
        }
        let count = max(1, ((height + 7) / 8) * ((width + 7) / 8))
        sum.withLock { sum in
            sum.frames += 1
            sum.light += Double(light) / Double(count)
        }
    }
}
SWIFT

swiftc \
  -parse-as-library \
  -swift-version 6 \
  -warnings-as-errors \
  -framework AppKit \
  -framework CoreMedia \
  -framework ScreenCaptureKit \
  "$WORK_DIR/DarkScreenProbe.swift" \
  -o "$WORK_DIR/DarkScreenProbe"

set -- "$WORK_DIR/DarkScreenProbe"
if [ "$SECONDS_SHOWN" -ne 0 ]; then
  set -- "$@" --cover "$SECONDS_SHOWN"
fi
if [ "$IS_CRASH_TEST" -eq 1 ]; then
  set -- "$@" --crash
fi
"$@"
