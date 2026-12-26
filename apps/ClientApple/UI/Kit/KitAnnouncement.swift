import SwiftUI

extension View {
    func kitAnnouncing(_ message: LocalizedStringResource?, isInitial: Bool = false) -> some View {
        onChange(of: message, initial: isInitial) { _, message in
            if let message {
                AccessibilityNotification.Announcement(String(localized: message)).post()
            }
        }
    }

    func kitSpeaking(_ sentences: [LocalizedStringResource], about name: String? = nil) -> some View {
        task(id: sentences) {
            guard !sentences.isEmpty else {
                return
            }
            let subject = name.map { ["\($0),"] } ?? []
            let text = (subject + sentences.map { String(localized: $0) }).joined(separator: " ")
            AccessibilityNotification.Announcement(text).post()
        }
    }
}
