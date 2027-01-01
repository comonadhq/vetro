import Foundation

enum ThisDevice {
    static let name = kind(
        of: ProcessInfo.processInfo.environment["SIMULATOR_MODEL_IDENTIFIER"]
            ?? ClientTailnetSettings.hardwareModelIdentifier()
    )

    static func kind(of identifier: String?) -> String {
        identifier?.hasPrefix("iPad") == true ? "iPad" : "iPhone"
    }
}
