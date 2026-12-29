import ActivityKit
import Foundation

struct ConnectionActivity: ActivityAttributes {
    let started: Date

    enum ContentState: String, Codable, Hashable, Sendable {
        case connected, viewing, paused, reconnecting, attention
    }
}
