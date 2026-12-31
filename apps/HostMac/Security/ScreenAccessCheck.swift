import CoreGraphics
import Foundation
import ScreenCaptureKit

enum ScreenCheckResult: Equatable, Sendable {
    case worked
    case refused
    case failed
}

struct ScreenAccessCheck: Sendable {
    static let live = Self(take: takeSmallPicture)

    let take: @Sendable () async -> ScreenCheckResult

    static func result(of error: any Error) -> ScreenCheckResult {
        let error = error as NSError
        let isRefusal = error.domain == SCStreamErrorDomain && error.code == SCStreamError.userDeclined.rawValue
        return isRefusal ? .refused : .failed
    }

    @concurrent
    private static func takeSmallPicture() async -> ScreenCheckResult {
        do {
            let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
            guard let display = content.displays.first else {
                return .failed
            }
            let size = SCStreamConfiguration()
            size.width = 2
            size.height = 2
            size.showsCursor = false
            _ = try await SCScreenshotManager.captureImage(
                contentFilter: SCContentFilter(display: display, excludingWindows: []),
                configuration: size
            )
            return .worked
        } catch {
            return result(of: error)
        }
    }
}

extension ScreenPlace {
    static let present = Self(
        macOSBuild: ProcessInfo.processInfo.operatingSystemVersionString,
        vetroVersion: Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "0"
    )
}

func screenCheckLine(
    for access: HostScreenAccess,
    now: Date,
    calendar: Calendar = .current,
    locale: Locale = .current
) -> String {
    guard let proof = access.proof else {
        return "Not checked yet"
    }
    var style = Date.FormatStyle(date: .omitted, time: .shortened)
    style.calendar = calendar
    style.timeZone = calendar.timeZone
    style.locale = locale
    let time = proof.takenAt.formatted(style)
    if calendar.isDate(proof.takenAt, inSameDayAs: now) {
        return "Checked today, \(time)"
    }
    if let yesterday = calendar.date(byAdding: .day, value: -1, to: now),
       calendar.isDate(proof.takenAt, inSameDayAs: yesterday) {
        return "Checked yesterday, \(time)"
    }
    return "Checked on \(proof.takenAt.formatted(date: .abbreviated, time: .omitted))"
}
