import CloudKit
import UserNotifications

final class ArrivalService: UNNotificationServiceExtension {
    override func didReceive(
        _ request: UNNotificationRequest,
        withContentHandler contentHandler: @escaping (UNNotificationContent) -> Void
    ) {
        let arrivedAt = Date()
        if let notification = CKNotification(
               fromRemoteNotificationDictionary: request.content
                   .userInfo
           ) as? CKQueryNotification,
           let fields = notification.recordFields,
           let place = (fields["place"] as? String)?.split(separator: "/").map(String.init), place.count == 2,
           let number = Int(place[1]),
           let condition = fields["condition"] as? String,
           let sentAt = Self.date(fields["sentAt"]) {
            ArrivalFile.append(Arrival(
                run: place[0], number: number, condition: condition, sentAt: sentAt, arrivedAt: arrivedAt
            ))
        }
        contentHandler(request.content)
    }

    private static func date(_ value: Any?) -> Date? {
        if let date = value as? Date {
            return date
        }
        return (value as? NSNumber).map { Date(timeIntervalSinceReferenceDate: $0.doubleValue) }
    }
}
