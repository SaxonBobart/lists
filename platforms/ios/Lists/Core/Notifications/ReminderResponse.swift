import Foundation
import UserNotifications

/// Only the document version the person saw may be changed from an alert.
/// The digest includes the open recurrence ID and the on-disk newline rules.
struct ReminderReceipt: Equatable, Sendable {
    static let category = "lists.reminder.completable"
    static let snoozeOnlyCategory = "lists.reminder"
    static let action = "lists.reminder.complete"
    private static let key = "lists.reminder.revision"

    let itemID: UUID
    let canComplete: Bool
    private let revision: String

    init?(_ item: Item) {
        guard !item.isComplete(at: .now), item.deletedAt == nil,
              item.reminder?.enabled == true, item.due != nil,
              let document = try? FrontmatterCodec.encode(item) else { return nil }
        itemID = item.id
        canComplete = item.type == .task || item.type == .event && item.completable
        revision = FrontmatterCodec.revision(document)
    }

    func attach(to content: UNMutableNotificationContent) {
        content.categoryIdentifier = canComplete ? Self.category : Self.snoozeOnlyCategory
        content.userInfo[Self.key] = revision
    }

    init?(request: UNNotificationRequest) {
        let category = request.content.categoryIdentifier
        guard category == Self.category || category == Self.snoozeOnlyCategory,
              let digest = request.content.userInfo[Self.key] as? String,
              digest.utf8.count == 44, Data(base64Encoded: digest)?.count == 32,
              let id = NotificationScheduler.itemId(from: request.identifier) else { return nil }
        itemID = id
        canComplete = category == Self.category
        revision = digest
    }

    static func notificationCategory(completable: Bool = true) -> UNNotificationCategory {
        var actions: [UNNotificationAction] = []
        if completable {
            actions.append(UNNotificationAction(identifier: action, title: "Mark Complete", options: [.authenticationRequired]))
        }
        for option in ReminderDelay.allCases {
            actions.append(UNNotificationAction(identifier: option.rawValue, title: option.title,
                                                options: [.authenticationRequired]))
        }
        return UNNotificationCategory(identifier: completable ? category : snoozeOnlyCategory,
                                      actions: actions, intentIdentifiers: [])
    }
}

enum ReminderDelay: String, CaseIterable, Sendable {
    case tenMinutes = "lists.reminder.delay.ten"
    case oneHour = "lists.reminder.delay.hour"

    var title: String {
        switch self {
        case .tenMinutes: "Remind Me in 10 Minutes"
        case .oneHour: "Remind Me in an Hour"
        }
    }

    func fireDate(after now: Date) -> Date {
        now.addingTimeInterval(self == .tenMinutes ? 600 : 3600)
    }
}

enum ReminderResponse: Equatable, Sendable {
    case open(UUID)
    case complete(ReminderReceipt)
    case snooze(ReminderReceipt, ReminderDelay)

    init?(action: String, request: UNNotificationRequest) {
        guard let id = NotificationScheduler.itemId(from: request.identifier) else { return nil }
        switch action {
        case UNNotificationDefaultActionIdentifier:
            self = .open(id)
        case ReminderReceipt.action:
            guard let receipt = ReminderReceipt(request: request), receipt.canComplete else { return nil }
            self = .complete(receipt)
        default:
            guard let delay = ReminderDelay(rawValue: action), let receipt = ReminderReceipt(request: request) else { return nil }
            self = .snooze(receipt, delay)
        }
    }
}
