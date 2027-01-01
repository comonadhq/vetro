import Foundation

enum FullRun {
    static let isOn = ProcessInfo.processInfo.environment["VETRO_FULL_TESTS"] == "1"
}
