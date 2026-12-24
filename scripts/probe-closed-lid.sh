#!/bin/sh
set -eu

MODE="read"
MINUTES=5

usage() {
  cat <<'USAGE'
Usage: scripts/probe-closed-lid.sh [--control [minutes] | --hold [minutes] | --release]

Probe for "Keep the Session when the lid closes" (#249).
With no option, it reads the lid, the power and the displays, and it changes nothing.

Options:
  --control [minutes]  Write one line each second, with no change of the lid rule.
  --hold [minutes]     Ask macOS to ignore the lid, keep the Mac awake and write one line each second.
                       The normal lid rule comes back at the end, after Control-C and after a crash.
  --release            Bring the normal lid rule back now.

Minutes are 1 to 6, and 5 with no number.
Before --hold: save your work, stop builds, disconnect external displays and put the Mac on a hard table.
USAGE
}

while [ "$#" -gt 0 ]; do
  case "$1" in
    --control|--hold)
      MODE=${1#--}
      if [ "$#" -ge 2 ]; then
        case "$2" in
          ''|*[!0-9]*) ;;
          *)
            MINUTES="$2"
            shift
            ;;
        esac
      fi
      shift
      ;;
    --release)
      MODE=release
      shift
      ;;
    --help|-h)
      usage
      exit 0
      ;;
    *)
      echo "Unknown argument: $1" >&2
      exit 2
      ;;
  esac
done

if [ "$MINUTES" -lt 1 ]; then
  MINUTES=1
elif [ "$MINUTES" -gt 6 ]; then
  MINUTES=6
fi

WORK_DIR=$(mktemp -d "${TMPDIR:-/tmp}/vetro-closed-lid.XXXXXX")
cleanup() {
  trap '' HUP INT TERM
  if [ "$MODE" = hold ] && [ -x "$WORK_DIR/ClosedLidProbe" ]; then
    "$WORK_DIR/ClosedLidProbe" release || echo "normal lid rule: NOT back. Run scripts/probe-closed-lid.sh --release" >&2
  fi
  rm -rf "$WORK_DIR"
}
trap cleanup EXIT
trap "trap '' HUP INT TERM; exit 130" HUP INT TERM

cat <<'SWIFT' > "$WORK_DIR/ClosedLidProbe.swift"
import CoreGraphics
import Foundation
import IOKit
import IOKit.ps
import IOKit.pwr_mgt

@main
enum ClosedLidProbe {
    static func main() {
        setvbuf(stdout, nil, _IOLBF, 0)
        let words = CommandLine.arguments.dropFirst()
        switch words.first {
        case "release":
            let isBack = ignoreLid(false)
            print("normal lid rule: \(isBack ? "back" : "FAILED")")
            exit(isBack ? 0 : 1)
        case "hold":
            let holds = [kIOPMAssertionTypePreventUserIdleSystemSleep, kIOPMAssertionTypePreventUserIdleDisplaySleep]
                .compactMap(hold)
            print("ignore the lid: \(ignoreLid(true) ? "yes" : "FAILED"), keep awake: \(holds.count) of 2")
            writeLines(minutes: words.dropFirst().first.flatMap(Double.init) ?? 1) { _ = ignoreLid(true) }
            holds.forEach { IOPMAssertionRelease($0) }
            print("normal lid rule: \(ignoreLid(false) ? "back" : "FAILED")")
        case "control":
            writeLines(minutes: words.dropFirst().first.flatMap(Double.init) ?? 1)
        default:
            print("macOS \(ProcessInfo.processInfo.operatingSystemVersionString)")
            print(line(gap: 0))
            print("Nothing changed. Use --control or --hold for a run.")
        }
    }

    private static func writeLines(minutes: Double, afterEachLine: () -> Void = {}) {
        let end = Date().addingTimeInterval(minutes * 60)
        var last = Date()
        var longest = 0.0
        while Date() < end {
            Thread.sleep(forTimeInterval: 1)
            let gap = Date().timeIntervalSince(last)
            last = Date()
            longest = max(longest, gap)
            print(line(gap: gap))
            afterEachLine()
        }
        print("longest gap: \(String(format: "%.1f", longest)) s. A gap over 5 s means that the Mac slept.")
    }

    private static func line(gap: Double) -> String {
        let time = Date().formatted(date: .omitted, time: .standard)
        let heat = ["nominal", "fair", "serious", "critical"][min(3, ProcessInfo.processInfo.thermalState.rawValue)]
        return "\(time) \(lid()) \(power()) heat=\(heat) displays=\(displays()) gap=\(String(format: "%.1f", gap))"
    }

    private static func lid() -> String {
        let root = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("IOPMrootDomain"))
        guard root != 0 else {
            return "lid=unknown"
        }
        defer { IOObjectRelease(root) }
        func isSet(_ key: String) -> Bool? {
            IORegistryEntryCreateCFProperty(root, key as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue() as? Bool
        }
        let state = isSet("AppleClamshellState").map { $0 ? "closed" : "open" } ?? "none"
        let rule = isSet("AppleClamshellCausesSleep").map { $0 ? "sleep" : "ignore" } ?? "unknown"
        return "lid=\(state) rule=\(rule)"
    }

    private static func power() -> String {
        guard let info = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
              let source = IOPSGetProvidingPowerSourceType(info)?.takeUnretainedValue() as String?,
              let list = IOPSCopyPowerSourcesList(info)?.takeRetainedValue() as? [CFTypeRef]
        else {
            return "power=unknown"
        }
        let percent = list.lazy.compactMap { item -> Int? in
            let details = IOPSGetPowerSourceDescription(info, item)?.takeUnretainedValue() as? [String: Any]
            return details?[kIOPSCurrentCapacityKey] as? Int
        }.first
        return "power=\(source == kIOPSACPowerValue ? "cable" : "battery") battery=\(percent.map(String.init) ?? "none")"
    }

    private static func displays() -> String {
        var ids = [CGDirectDisplayID](repeating: 0, count: 16)
        var count: UInt32 = 0
        guard CGGetOnlineDisplayList(16, &ids, &count) == .success else {
            return "unknown"
        }
        return ids.prefix(Int(count)).map { id in
            "\(id)" + (CGDisplayIsBuiltin(id) != 0 ? "b" : "") + (CGDisplayIsAsleep(id) != 0 ? "z" : "")
                + (CGDisplayIsInMirrorSet(id) != 0 ? "m" : "")
        }.joined(separator: ",")
    }

    private static func hold(_ kind: String) -> IOPMAssertionID? {
        var id = IOPMAssertionID(0)
        let level = IOPMAssertionLevel(kIOPMAssertionLevelOn)
        let result = IOPMAssertionCreateWithName(kind as CFString, level, "Vetro closed lid probe" as CFString, &id)
        return result == kIOReturnSuccess ? id : nil
    }

    private static func ignoreLid(_ isIgnored: Bool) -> Bool {
        let port = IOPMFindPowerManagement(kIOMainPortDefault)
        guard port != 0 else {
            return false
        }
        defer { IOServiceClose(port) }
        var value: UInt64 = isIgnored ? 1 : 0
        let selector = UInt32(kPMSetClamshellSleepState)
        return IOConnectCallScalarMethod(port, selector, &value, 1, nil, nil) == KERN_SUCCESS
    }
}
SWIFT

swiftc \
  -parse-as-library \
  -swift-version 6 \
  -warnings-as-errors \
  -framework CoreGraphics \
  -framework IOKit \
  "$WORK_DIR/ClosedLidProbe.swift" \
  -o "$WORK_DIR/ClosedLidProbe"

if [ "$MODE" = read ] || [ "$MODE" = release ]; then
  "$WORK_DIR/ClosedLidProbe" "$MODE"
  exit 0
fi

START=$(date '+%Y-%m-%d %H:%M:%S')
END=$(date -v+"$MINUTES"M '+%Y-%m-%d %H:%M:%S')
REPORT="$PWD/closed-lid-$MODE-$(date '+%H%M%S').txt"
"$WORK_DIR/ClosedLidProbe" "$MODE" "$MINUTES" | tee "$REPORT"
{
  echo "=== sleep and wake lines of macOS from $START to $END ==="
  pmset -g log | awk -v start="$START" -v end="$END" '$1 " " $2 >= start && $1 " " $2 <= end' \
    | grep -E 'Clamshell Sleep|Entering Sleep|Entering DarkWake|Wake from' || echo "none"
} | tee -a "$REPORT"
echo "Report: $REPORT"
