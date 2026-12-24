import SwiftUI

extension View {
    func kitAnnouncing(_ message: LocalizedStringResource?) -> some View {
        onChange(of: message) { _, message in
            if let message {
                AccessibilityNotification.Announcement(String(localized: message)).post()
            }
        }
    }
}
