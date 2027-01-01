import SwiftUI
import UIKit

enum AppSettings {
    static var url: URL? {
        URL(string: UIApplication.openSettingsURLString)
    }
}

struct AppSettingsRow: View {
    @Environment(\.openURL) private var openURL

    var body: some View {
        KitActionRow(title: "Open Settings") {
            AppSettings.url.map { openURL($0) }
        }
        .accessibilityIdentifier("settings.open")
    }
}
