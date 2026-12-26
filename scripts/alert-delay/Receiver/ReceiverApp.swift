import CloudKit
import SwiftUI
import UIKit
import UserNotifications

@main
struct ReceiverApp: App {
    var body: some Scene {
        WindowGroup { ReceiverView() }
    }
}

@MainActor
@Observable
final class Receiver {
    private static let subscriptionID = "delay-probe"

    private(set) var message = "Tap Start. Then lock the iPhone."
    private(set) var summaries: [DelaySummary] = []

    func start() async {
        do {
            let center = UNUserNotificationCenter.current()
            guard try await center.requestAuthorization(options: [.alert, .sound]) else {
                message = "Allow notifications in the Settings app."
                return
            }
            UIApplication.shared.registerForRemoteNotifications()
            let subscription = CKQuerySubscription(
                recordType: Probe.recordType,
                predicate: NSPredicate(value: true),
                subscriptionID: Self.subscriptionID,
                options: .firesOnRecordCreation
            )
            let info = CKSubscription.NotificationInfo()
            info.alertBody = Probe.alertText
            info.soundName = "default"
            info.shouldSendMutableContent = true
            info.desiredKeys = ["place", "condition", "sentAt"]
            subscription.notificationInfo = info
            let database = CKContainer(identifier: Probe.container).privateCloudDatabase
            _ = try await database.save(subscription)
            message = "Ready. Close the app, lock the iPhone and start the Mac app."
        } catch {
            message = "Failed: \(error.localizedDescription)"
        }
    }

    func reload() {
        summaries = DelaySummary.all(ArrivalFile.load())
    }

    func clear() {
        ArrivalFile.clear()
        reload()
    }
}

struct ReceiverView: View {
    @State private var receiver = Receiver()
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        List {
            Section {
                Text(receiver.message)
                Button("Start") { Task { await receiver.start() } }
                Button("Delete the Times", role: .destructive) { receiver.clear() }
            }
            ForEach(receiver.summaries, id: \.run) { summary in
                Section("\(summary.condition), run \(summary.run.prefix(4))") {
                    LabeledContent("Alerts", value: "\(summary.count) of 50")
                    LabeledContent(
                        "Median",
                        value: summary.median.formatted(.number.precision(.fractionLength(1))) + " s"
                    )
                    LabeledContent("p95", value: summary.p95.formatted(.number.precision(.fractionLength(1))) + " s")
                    LabeledContent(
                        "Slowest",
                        value: summary.slowest.formatted(.number.precision(.fractionLength(1))) + " s"
                    )
                }
            }
        }
        .onChange(of: scenePhase, initial: true) { receiver.reload() }
    }
}
