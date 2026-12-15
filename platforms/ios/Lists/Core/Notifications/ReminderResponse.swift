import Foundation
import UserNotifications

/// Only the document version the user saw can be completed from an alert.
/// The digest includes the open recurrence ID and the on-disk newline rules.
struct ReminderReceipt: Equatable, Sendable {
    static let category = "lists.reminder.completable"
    static let action = "lists.reminder.complete"
    private static let key = "lists.reminder.revision"

    let itemID: UUID
    private let revision: String

    init?(_ item: Item) {
        guard item.type == .task || item.type == .event && item.completable,
              !item.done, item.deletedAt == nil, item.reminder?.enabled == true, item.due != nil,
              let document = try? FrontmatterCodec.encode(item) else { return nil }
        itemID = item.id
        revision = FrontmatterCodec.revision(document)
    }

    func attach(to content: UNMutableNotificationContent) {
        content.categoryIdentifier = Self.category
        content.userInfo[Self.key] = revision
    }

    init?(request: UNNotificationRequest) {
        guard request.content.categoryIdentifier == Self.category,
              let digest = request.content.userInfo[Self.key] as? String,
              digest.utf8.count == 44, Data(base64Encoded: digest)?.count == 32,
              let id = NotificationScheduler.itemId(from: request.identifier) else { return nil }
        itemID = id
        revision = digest
    }

    static func notificationCategory() -> UNNotificationCategory {
        let complete = UNNotificationAction(identifier: action, title: "Mark Complete", options: [.authenticationRequired])
        return UNNotificationCategory(identifier: category, actions: [complete], intentIdentifiers: [])
    }
}

enum ReminderResponse: Equatable, Sendable {
    case open(UUID)
    case complete(ReminderReceipt)

    init?(action: String, request: UNNotificationRequest) {
        guard let id = NotificationScheduler.itemId(from: request.identifier) else { return nil }
        switch action {
        case UNNotificationDefaultActionIdentifier:
            self = .open(id)
        case ReminderReceipt.action:
            guard let receipt = ReminderReceipt(request: request) else { return nil }
            self = .complete(receipt)
        default:
            return nil
        }
    }
}
