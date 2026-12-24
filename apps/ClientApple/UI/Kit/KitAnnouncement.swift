import SwiftUI

extension View {
    func kitAnnouncing(_ message: LocalizedStringResource?) -> some View {
        onChange(of: message) { _, message in
            if let message {
                AccessibilityNotification.Announcement(String(localized: message)).post()
            }
        }
    }

    func kitSpeaking(_ sentences: [LocalizedStringResource]) -> some View {
        task(id: sentences) {
            guard !sentences.isEmpty else {
                return
            }
            let text = sentences.map { String(localized: $0) }.joined(separator: " ")
            AccessibilityNotification.Announcement(text).post()
        }
    }
}
