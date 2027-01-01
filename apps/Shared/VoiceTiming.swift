import Foundation

enum VoiceTiming {
    static let longestQuiet = Duration.seconds(45)
    static let longestFinish = Duration.seconds(3)
    static let hold = Duration.milliseconds(350)
}
