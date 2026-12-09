#!/bin/sh
set -eu

OBSERVE_LOCK=0
OBSERVE_SECONDS=30
POST_SINGLE_A=0

while [ "$#" -gt 0 ]; do
  case "$1" in
    --observe-lock)
      OBSERVE_LOCK=1
      if [ "$#" -ge 2 ]; then
        case "$2" in
          ''|*[!0-9]*)
            ;;
          *)
            OBSERVE_SECONDS="$2"
            shift
            ;;
        esac
      fi
      shift
      ;;
    --post-single-a-when-locked)
      POST_SINGLE_A=1
      shift
      ;;
    --help|-h)
      cat <<'USAGE'
Usage: scripts/probe-lock-screen.sh [--observe-lock [seconds]] [--post-single-a-when-locked]

No-password macOS Lock Screen diagnostic probe for Vetro B18/S2.
Default mode runs read-only checks without locking the screen or posting events.

Options:
  --observe-lock [seconds]     Poll session, Secure Input, and ScreenCaptureKit state at 1 Hz
                               while you manually lock (Control-Command-Q) and unlock the Mac.
                               Duration defaults to 30 seconds (clamped to 5..120).
  --post-single-a-when-locked  Requires --observe-lock. Once CGSSessionScreenIsLocked is true,
                               posts one harmless 'a' keyDown+keyUp (no Return, no password)
                               to .cghidEventTap so you can check for 0 or 1 dot at loginwindow.
USAGE
      exit 0
      ;;
    *)
      echo "Unknown argument: $1" >&2
      exit 2
      ;;
  esac
done

if [ "$POST_SINGLE_A" -eq 1 ] && [ "$OBSERVE_LOCK" -eq 0 ]; then
  echo "--post-single-a-when-locked requires --observe-lock" >&2
  exit 2
fi

if [ "$OBSERVE_SECONDS" -lt 5 ]; then
  OBSERVE_SECONDS=5
elif [ "$OBSERVE_SECONDS" -gt 120 ]; then
  OBSERVE_SECONDS=120
fi

WORK_DIR=$(mktemp -d "${TMPDIR:-/tmp}/vetro-b18-probe.XXXXXX")
cleanup() {
  rm -rf "$WORK_DIR"
}
trap cleanup EXIT

cat <<'SWIFT' > "$WORK_DIR/LockScreenProbe.swift"
import Carbon.HIToolbox
import CoreGraphics
import CoreHID
import CoreMedia
import CoreVideo
import Foundation
@preconcurrency import IOKit
@preconcurrency import IOKit.hid
import ScreenCaptureKit
import Security
import Synchronization

struct FrameStatusSnapshot: Sendable {
    var counts: [Int: Int] = [:]
    var completeWithImage = 0
    var becameInactive = false
    var stopError: String?
}

final class ProbeStreamDelegate: NSObject, SCStreamOutput, SCStreamDelegate, Sendable {
    private let state = Mutex<FrameStatusSnapshot>(FrameStatusSnapshot())

    func stream(_: SCStream, didOutputSampleBuffer sampleBuffer: CMSampleBuffer, of type: SCStreamOutputType) {
        guard type == .screen, CMSampleBufferIsValid(sampleBuffer) else {
            return
        }
        let attachments = CMSampleBufferGetSampleAttachmentsArray(
            sampleBuffer,
            createIfNecessary: false
        ) as? [[SCStreamFrameInfo: Any]]
        let statusRaw = (attachments?.first?[.status] as? NSNumber)?.intValue ?? -1
        let hasImage = CMSampleBufferGetImageBuffer(sampleBuffer) != nil
        state.withLock { snapshot in
            snapshot.counts[statusRaw, default: 0] += 1
            if statusRaw == SCFrameStatus.complete.rawValue, hasImage {
                snapshot.completeWithImage += 1
            }
        }
    }

    func stream(_: SCStream, didStopWithError error: any Error) {
        state.withLock { $0.stopError = "\(error)" }
    }

    func streamDidBecomeInactive(_: SCStream) {
        state.withLock { $0.becameInactive = true }
    }

    func takeAndResetCounts() -> FrameStatusSnapshot {
        state.withLock { snapshot in
            let current = snapshot
            snapshot.counts.removeAll()
            snapshot.completeWithImage = 0
            return current
        }
    }
}

struct SessionStateSummary: Sendable {
    let available: Bool
    let isLocked: Bool
    let onConsole: Bool
    let loginDone: Bool
    let keyNames: [String]
}

@main
struct LockScreenProbe {
    static func main() async {
        let args = Set(CommandLine.arguments.dropFirst())
        let observeLock = args.contains("--observe-lock")
        let postSingleA = args.contains("--post-single-a-when-locked")
        let seconds = parseDuration(CommandLine.arguments)

        printBaselineDiagnostics()
        await runScreenCapturePositiveControl()

        if observeLock {
            await runLockObserver(durationSeconds: seconds, postSingleA: postSingleA)
        }
    }

    private static func parseDuration(_ arguments: [String]) -> Int {
        guard let flagIndex = arguments.firstIndex(of: "--seconds"),
              arguments.indices.contains(flagIndex + 1),
              let parsed = Int(arguments[flagIndex + 1])
        else {
            return 30
        }
        return min(120, max(5, parsed))
    }

    private static func readSessionState() -> SessionStateSummary {
        guard let dict = CGSessionCopyCurrentDictionary() as? [String: Any] else {
            return SessionStateSummary(
                available: false,
                isLocked: false,
                onConsole: false,
                loginDone: false,
                keyNames: []
            )
        }
        let isLocked = (dict["CGSSessionScreenIsLocked"] as? Bool) ?? false
        let onConsole = (dict[kCGSessionOnConsoleKey as String] as? Bool) ?? false
        let loginDone = (dict[kCGSessionLoginDoneKey as String] as? Bool) ?? false
        return SessionStateSummary(
            available: true,
            isLocked: isLocked,
            onConsole: onConsole,
            loginDone: loginDone,
            keyNames: dict.keys.sorted()
        )
    }

    private static func printBaselineDiagnostics() {
        let session = readSessionState()
        print("=== macOS & Session ===")
        print("osVersion: \(ProcessInfo.processInfo.operatingSystemVersionString)")
        print("sessionAvailable: \(session.available)")
        print("CGSSessionScreenIsLocked: \(session.isLocked)")
        print("kCGSessionOnConsoleKey: \(session.onConsole)")
        print("kCGSessionLoginDoneKey: \(session.loginDone)")
        print("sessionKeys: \(session.keyNames.joined(separator: ", "))")

        print("=== Secure Event Input & TCC ===")
        let beforeSecure = IsSecureEventInputEnabled()
        let enableStatus = EnableSecureEventInput()
        let duringSecure = IsSecureEventInputEnabled()
        let disableStatus = DisableSecureEventInput()
        let afterSecure = IsSecureEventInputEnabled()
        print(
            "IsSecureEventInputEnabled: baseline=\(beforeSecure) " +
                "afterEnable=\(duringSecure)(status=\(enableStatus)) " +
                "afterDisable=\(afterSecure)(status=\(disableStatus))"
        )
        print("AXIsProcessTrusted: \(AXIsProcessTrusted())")
        print("CGPreflightPostEventAccess: \(CGPreflightPostEventAccess())")
        print("CGPreflightListenEventAccess: \(CGPreflightListenEventAccess())")
        print("CGPreflightScreenCaptureAccess: \(CGPreflightScreenCaptureAccess())")

        print("=== Entitlements & Keychain Negative Control ===")
        let entitlementKeys = readSelfEntitlementKeys()
        print("entitlementKeys: \(entitlementKeys.isEmpty ? "none" : entitlementKeys.joined(separator: ", "))")
        let dpStatus = probeDataProtectionKeychainWithoutEntitlement()
        print(
            "dataProtectionKeychainAdd: OSStatus=\(dpStatus) " +
                "(errSecMissingEntitlement=\(errSecMissingEntitlement))"
        )

        print("=== Virtual HID Negative Control ===")
        let (coreHIDCreated, ioKitCreated) = probeVirtualHIDWithoutEntitlement()
        print("CoreHID.HIDVirtualDevice.init: \(coreHIDCreated ? "created" : "nil")")
        print("IOHIDUserDeviceCreateWithProperties: \(ioKitCreated ? "created" : "nil")")
    }

    private static func readSelfEntitlementKeys() -> [String] {
        var selfCode: SecCode?
        guard SecCodeCopySelf([], &selfCode) == errSecSuccess, let code = selfCode else {
            return []
        }
        var staticCode: SecStaticCode?
        guard SecCodeCopyStaticCode(code, [], &staticCode) == errSecSuccess, let staticRef = staticCode else {
            return []
        }
        var info: CFDictionary?
        let flags = SecCSFlags(rawValue: kSecCSSigningInformation)
        guard SecCodeCopySigningInformation(staticRef, flags, &info) == errSecSuccess,
              let dict = info as? [String: Any],
              let entitlements = dict[kSecCodeInfoEntitlementsDict as String] as? [String: Any]
        else {
            return []
        }
        return entitlements.keys.sorted()
    }

    private static func probeDataProtectionKeychainWithoutEntitlement() -> OSStatus {
        let account = "vetro-b18-s2-probe-\(UUID().uuidString)"
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: "uk.co.comonad.vetro.b18.probe",
            kSecAttrAccount as String: account,
            kSecUseDataProtectionKeychain as String: true,
            kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly,
            kSecValueData as String: Data("probe".utf8)
        ]
        let status = SecItemAdd(query as CFDictionary, nil)
        if status == errSecSuccess {
            var deleteQuery = query
            deleteQuery.removeValue(forKey: kSecValueData as String)
            deleteQuery.removeValue(forKey: kSecAttrAccessible as String)
            _ = SecItemDelete(deleteQuery as CFDictionary)
        }
        return status
    }

    private static func probeVirtualHIDWithoutEntitlement() -> (coreHID: Bool, ioKit: Bool) {
        let keyboardDescriptor = Data([
            0x05, 0x01, 0x09, 0x06, 0xA1, 0x01,
            0x05, 0x07, 0x19, 0xE0, 0x29, 0xE7,
            0x15, 0x00, 0x25, 0x01, 0x75, 0x01, 0x95, 0x08, 0x81, 0x02,
            0x95, 0x01, 0x75, 0x08, 0x81, 0x01,
            0x95, 0x06, 0x75, 0x08, 0x15, 0x00, 0x25, 0x65,
            0x05, 0x07, 0x19, 0x00, 0x29, 0x65, 0x81, 0x00,
            0xC0
        ])
        let props = HIDVirtualDevice.Properties(
            descriptor: keyboardDescriptor,
            vendorID: 0x05AC,
            productID: 0x0001,
            transport: .virtual,
            product: "Vetro B18 Probe Keyboard",
            manufacturer: "Comonad"
        )
        let coreHIDDevice = HIDVirtualDevice(properties: props)
        let ioKitProps: [String: Any] = [
            kIOHIDReportDescriptorKey: keyboardDescriptor,
            kIOHIDVendorIDKey: 0x05AC,
            kIOHIDProductIDKey: 0x0001,
            kIOHIDProductKey: "Vetro B18 Probe Keyboard"
        ]
        let ioKitDevice = IOHIDUserDeviceCreateWithProperties(
            kCFAllocatorDefault,
            ioKitProps as CFDictionary,
            0
        )
        return (coreHIDDevice != nil, ioKitDevice != nil)
    }

    private static func runScreenCapturePositiveControl() async {
        print("=== ScreenCaptureKit Positive Control ===")
        do {
            let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
            print("shareableDisplays: \(content.displays.count)")
            guard let display = content.displays.first else {
                return
            }
            print("primaryDisplay: id=\(display.displayID) \(display.width)x\(display.height)")
            let (stream, delegate) = try await startProbeStream(for: display)
            try? await Task.sleep(for: .milliseconds(500))
            try? await stream.stopCapture()
            let snapshot = delegate.takeAndResetCounts()
            print("frames500ms: \(formatFrameSnapshot(snapshot))")
        } catch {
            print("ScreenCaptureKitError: \(error)")
        }
    }

    private static func startProbeStream(for display: SCDisplay) async throws -> (SCStream, ProbeStreamDelegate) {
        let filter = SCContentFilter(display: display, excludingWindows: [])
        let config = SCStreamConfiguration()
        config.width = min(display.width, 640)
        config.height = min(display.height, 360)
        config.minimumFrameInterval = CMTime(value: 1, timescale: 15)
        config.queueDepth = 2
        let delegate = ProbeStreamDelegate()
        let queue = DispatchQueue(label: "uk.co.comonad.vetro.b18.probe.sck")
        let stream = SCStream(filter: filter, configuration: config, delegate: delegate)
        try stream.addStreamOutput(delegate, type: .screen, sampleHandlerQueue: queue)
        try await stream.startCapture()
        return (stream, delegate)
    }

    private static func runLockObserver(durationSeconds: Int, postSingleA: Bool) async {
        print("=== Interactive Lock Observer (\(durationSeconds)s) ===")
        print("Manually lock the Mac with Control-Command-Q, wait 5 seconds, then unlock manually.")
        var stream: SCStream?
        var delegate: ProbeStreamDelegate?
        if let content = try? await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true),
           let display = content.displays.first,
           let started = try? await startProbeStream(for: display) {
            stream = started.0
            delegate = started.1
        }
        var didPostSingleA = false
        var lockedSeconds = 0
        for second in 1 ... durationSeconds {
            try? await Task.sleep(for: .seconds(1))
            let session = readSessionState()
            let secureInput = IsSecureEventInputEnabled()
            var postedNow = false
            if session.isLocked {
                lockedSeconds += 1
                if postSingleA, !didPostSingleA, lockedSeconds >= 2 {
                    postedNow = postSingleHarmlessKeyA()
                    didPostSingleA = true
                }
            }
            let frameSummary = delegate.map { formatFrameSnapshot($0.takeAndResetCounts()) } ?? "noStream"
            print(
                "t=\(second)s locked=\(session.isLocked) onConsole=\(session.onConsole) " +
                    "loginDone=\(session.loginDone) secureInput=\(secureInput) " +
                    "postedSingleA=\(postedNow) sck=[\(frameSummary)]"
            )
            fflush(stdout)
        }
        if let stream {
            try? await stream.stopCapture()
        }
    }

    private static func postSingleHarmlessKeyA() -> Bool {
        guard let source = CGEventSource(stateID: .hidSystemState),
              let keyDown = CGEvent(keyboardEventSource: source, virtualKey: 0x00, keyDown: true),
              let keyUp = CGEvent(keyboardEventSource: source, virtualKey: 0x00, keyDown: false)
        else {
            return false
        }
        keyDown.post(tap: .cghidEventTap)
        keyUp.post(tap: .cghidEventTap)
        return true
    }

    private static func formatFrameSnapshot(_ snapshot: FrameStatusSnapshot) -> String {
        let statuses = snapshot.counts.keys.sorted().map { raw in
            "\(statusLabel(raw))=\(snapshot.counts[raw] ?? 0)"
        }
        let statusText = statuses.isEmpty ? "none" : statuses.joined(separator: ",")
        return "\(statusText) completeImg=\(snapshot.completeWithImage) " +
            "inactive=\(snapshot.becameInactive) err=\(snapshot.stopError ?? "none")"
    }

    private static func statusLabel(_ raw: Int) -> String {
        switch SCFrameStatus(rawValue: raw) {
        case .complete: "complete"
        case .idle: "idle"
        case .blank: "blank"
        case .suspended: "suspended"
        case .started: "started"
        case .stopped: "stopped"
        default: "raw(\(raw))"
        }
    }
}
SWIFT

swiftc \
  -parse-as-library \
  -swift-version 6 \
  -warnings-as-errors \
  -framework Carbon \
  -framework CoreGraphics \
  -framework CoreHID \
  -framework CoreMedia \
  -framework CoreVideo \
  -framework IOKit \
  -framework ScreenCaptureKit \
  -framework Security \
  "$WORK_DIR/LockScreenProbe.swift" \
  -o "$WORK_DIR/LockScreenProbe"

set -- "$WORK_DIR/LockScreenProbe"
if [ "$OBSERVE_LOCK" -eq 1 ]; then
  set -- "$@" --observe-lock --seconds "$OBSERVE_SECONDS"
fi
if [ "$POST_SINGLE_A" -eq 1 ]; then
  set -- "$@" --post-single-a-when-locked
fi

"$@"

echo "=== Login Keychain Settings (read-only) ==="
security show-keychain-info "$HOME/Library/Keychains/login.keychain-db" 2>&1 || true
