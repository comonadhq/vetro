import Foundation

extension SampleDesktop {
    static func translated(from bundle: Bundle = .main) -> Self {
        var desktop = Self()
        desktop.tasks = [
            String(localized: "Book the train", bundle: bundle),
            String(localized: "Rent two bikes", bundle: bundle),
            String(localized: "Pack the camera", bundle: bundle)
        ]
        desktop.prompt = String(localized: "Type or say one more thing", bundle: bundle)
        desktop.words = .translated(from: bundle)
        return desktop
    }
}

extension SampleWords {
    static func translated(from bundle: Bundle = .main) -> Self {
        Self(
            photos: String(localized: "Photos", bundle: bundle),
            budget: String(localized: "Budget", bundle: bundle),
            tripPlan: String(localized: "Trip Plan", bundle: bundle),
            share: String(localized: "Share", bundle: bundle),
            headline: String(localized: "Four days by the sea", bundle: bundle),
            detail: String(localized: "Leave on Friday morning, back on Monday night.", bundle: bundle),
            expenses: [
                String(localized: "Train", bundle: bundle),
                String(localized: "Hotel", bundle: bundle),
                String(localized: "Bikes", bundle: bundle),
                String(localized: "Food", bundle: bundle)
            ],
            total: String(localized: "Total", bundle: bundle),
            stay: String(localized: "Where we stay", bundle: bundle),
            stayDetail: String(localized: "A small hotel above the harbor.", bundle: bundle),
            menus: [
                String(localized: "sample.menu.file", defaultValue: "File", bundle: bundle),
                String(localized: "sample.menu.edit", defaultValue: "Edit", bundle: bundle),
                String(localized: "sample.menu.view", defaultValue: "View", bundle: bundle),
                String(localized: "sample.menu.window", defaultValue: "Window", bundle: bundle),
                String(localized: "sample.menu.help", defaultValue: "Help", bundle: bundle)
            ],
            clock: String(localized: "Fri 9:41", bundle: bundle)
        )
    }
}
