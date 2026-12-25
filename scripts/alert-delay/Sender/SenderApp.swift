import CloudKit
import SwiftUI

@main
struct SenderApp: App {
    var body: some Scene {
        WindowGroup("Alert Delay Sender") {
            SenderView().frame(width: 460, height: 300)
        }
    }
}

@MainActor
@Observable
final class Sender {
    static let conditions = ["wifi", "cellular", "focus", "low-power"]
    static let mostRecords = 50

    var condition = conditions[0]
    private(set) var sent = 0
    private(set) var failures = 0
    private(set) var message = "Start the app on the iPhone first. Then lock the iPhone."
    private(set) var isRunning = false

    private let database = CKContainer(identifier: Probe.container).privateCloudDatabase

    func run() async {
        isRunning = true
        defer { isRunning = false }
        sent = 0
        failures = 0
        let run = UUID().uuidString
        for number in 1 ... Self.mostRecords {
            await send(number, of: run)
            let pause = Double.random(in: 20 ... 60)
            message = "Sent \(sent) of \(Self.mostRecords). Failed \(failures). Next in \(Int(pause)) seconds."
            guard await (try? Task.sleep(for: .seconds(pause))) != nil else {
                return
            }
        }
        message = "Done. Unlock the iPhone and open the app to read the times."
    }

    private func send(_ number: Int, of run: String) async {
        let record = CKRecord(recordType: Probe.recordType)
        record["place"] = "\(run)/\(number)"
        record["condition"] = condition
        record["sealed"] = Data((0 ..< Probe.sealedByteCount).map { _ in UInt8.random(in: 0 ... 255) })
        record["sentAt"] = Date()
        do {
            _ = try await database.save(record)
            sent += 1
        } catch {
            failures += 1
        }
    }
}

struct SenderView: View {
    @State private var sender = Sender()

    var body: some View {
        Form {
            Picker("Condition of the iPhone", selection: $sender.condition) {
                ForEach(Sender.conditions, id: \.self) { Text($0).tag($0) }
            }
            .disabled(sender.isRunning)
            Text(sender.message)
            Button("Send 50 Alerts") {
                Task { await sender.run() }
            }
            .disabled(sender.isRunning)
        }
        .padding(20)
    }
}
