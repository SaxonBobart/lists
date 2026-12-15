import Foundation

/// A Watch receives just enough information for a day list. There is no
/// generic item serializer or arbitrary document update in this protocol.
struct WatchAgenda: Codable, Equatable, Sendable {
    enum Kind: String, Codable, Sendable { case task, event, note }
    enum Section: String, Codable, CaseIterable, Sendable { case today, overdue, next, tasks }

    struct Row: Codable, Equatable, Sendable, Identifiable {
        let id: UUID
        let kind: Kind
        let title: String
        let list: String
        let start: Date?
        var end: Date?
        var allDay = false
        var alert = false
        var repeats = false
        var flagged = false
        /// Absent for read-only entries, including ordinary calendar events.
        var revision: String?
    }

    struct Group: Codable, Equatable, Sendable, Identifiable {
        let id: Section
        let rows: [Row]
        let omitted: Int
    }

    let generated: Date
    let defaultList: String?
    let groups: [Group]

    func row(_ id: UUID) -> Row? {
        for group in groups {
            if let row = group.rows.first(where: { $0.id == id }) { return row }
        }
        return nil
    }
}

struct WatchCommand: Codable, Equatable, Sendable, Identifiable {
    enum Action: Codable, Equatable, Sendable {
        case task(String)
        case note(String)
        case reminder(String, at: Date)
        case event(String, start: Date, end: Date)
        case complete(UUID, revision: String)

        var captureText: String? {
            switch self {
            case .task(let text), .note(let text), .reminder(let text, _), .event(let text, _, _): text
            case .complete: nil
            }
        }

        var isValid: Bool {
            if let text = captureText {
                guard text.utf8.count <= WatchCommand.textLimit,
                      !text.utf8.contains(0),
                      !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return false }
            }
            switch self {
            case .task, .note: return true
            case .reminder(_, let time): return Self.validDate(time)
            case .event(_, let start, let end):
                return Self.validDate(start) && Self.validDate(end) && end > start
            case .complete(_, let revision):
                return revision.utf8.count == 44 && Data(base64Encoded: revision)?.count == 32
            }
        }

        private static func validDate(_ date: Date) -> Bool {
            date > .distantPast && date < .distantFuture
        }
    }

    static let textLimit = 4_096
    let id: UUID
    let created: Date
    let action: Action

    init(id: UUID = UUID(), created: Date = .now, action: Action) {
        self.id = id
        self.created = created
        self.action = action
    }

    var isValid: Bool {
        guard created.timeIntervalSinceReferenceDate.isFinite else { return false }
        if case .complete(let itemID, _) = action, itemID == id { return false }
        return action.isValid
    }
}

struct WatchReceipt: Codable, Equatable, Sendable, Identifiable {
    enum Result: String, Codable, Sendable {
        case saved, completed
        case scheduled, quiet, summarized, unconfirmed
        case changed, expired, notificationsOff, noDestination, invalid, checkPhone
        case retry

        var succeeded: Bool {
            switch self {
            case .saved, .completed, .scheduled, .quiet, .summarized, .unconfirmed: true
            default: false
            }
        }
    }

    let id: UUID
    let result: Result

    /// A receipt from a different operation must never drop an unsent edit.
    func applies(to command: WatchCommand) -> Bool {
        guard id == command.id else { return false }
        switch (result, command.action) {
        case (.saved, .task), (.saved, .event), (.saved, .note),
             (.completed, .complete), (.changed, .complete),
             (.scheduled, .reminder), (.quiet, .reminder), (.summarized, .reminder),
             (.unconfirmed, .reminder), (.expired, .reminder), (.notificationsOff, .reminder):
            return true
        case (.noDestination, _): return command.action.captureText != nil
        case (.invalid, _), (.retry, _), (.checkPhone, _): return true
        default: return false
        }
    }
}

/// All messages are bounded, versioned binary property lists. The watch keeps
/// its own pending commands until an explicit receipt arrives from the phone.
enum WatchMessage: Codable, Equatable, Sendable {
    case refresh
    case command(WatchCommand)
    case receipt(WatchReceipt)
    case agenda(WatchAgenda)
    case unavailable

    /// Simulator pairs support interactive messages but do not deliver
    /// background transfers. Keep the device code type-checked on both.
    static var supportsBackgroundTransfers: Bool {
        #if targetEnvironment(simulator)
        false
        #else
        true
        #endif
    }

    static let key = "lists.watch.v1"
    static let maxBytes = 48 * 1_024
    enum Failure: Error { case unsupported, invalid, tooLarge }

    private struct Packet: Codable {
        let version: Int
        let message: WatchMessage
    }

    func encoded() throws -> Data {
        if case .command(let command) = self, !command.isValid { throw Failure.invalid }
        let encoder = PropertyListEncoder()
        encoder.outputFormat = .binary
        let bytes = try encoder.encode(Packet(version: 1, message: self))
        guard bytes.count <= Self.maxBytes else { throw Failure.tooLarge }
        return bytes
    }

    static func decode(_ data: Data) throws -> Self {
        guard data.count <= maxBytes else { throw Failure.tooLarge }
        let packet = try PropertyListDecoder().decode(Packet.self, from: data)
        guard packet.version == 1 else { throw Failure.unsupported }
        if case .command(let command) = packet.message, !command.isValid { throw Failure.invalid }
        return packet.message
    }
}
