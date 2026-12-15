import Foundation
import Observation

@MainActor @Observable final class WatchLibrary {
    static let shared = WatchLibrary()

    enum Connection {
        case connecting, reachable, offline, sample
    }

    private(set) var outbox: WatchOutbox?
    private(set) var connection: Connection = .connecting
    private(set) var status: String?
    private(set) var refreshing = false
    var problem: String?

    @ObservationIgnored private var phone: WatchPhoneSession?
    @ObservationIgnored private var statusTimer: Task<Void, Never>?
    private let sample: Bool

    init() {
        #if DEBUG
        sample = ProcessInfo.processInfo.arguments.contains("--watch-sample-data")
        #else
        sample = false
        #endif
        open()
    }

    func open() {
        guard outbox == nil else { return }
        do {
            var folder = URL.applicationSupportDirectory.appending(path: sample ? "Sample" : "Lists", directoryHint: .isDirectory)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            var values = URLResourceValues()
            values.isExcludedFromBackup = true
            try folder.setResourceValues(values)
            let queue = try WatchOutbox(url: folder.appending(path: "Watch.plist"))
            #if DEBUG
            if sample {
                if queue.agenda == nil { try queue.receive(Self.example()) }
                outbox = queue
                connection = .sample
                return
            }
            #endif
            outbox = queue
            let transport = WatchPhoneSession(library: self)
            phone = transport
            transport.start()
        } catch {
            problem = "Lists couldn’t open the watch’s saved changes. Try again after unlocking your watch."
        }
    }

    func refresh() {
        if outbox == nil { open() }
        if sample { return }
        phone?.synchronize()
    }

    func backgroundRefresh() async {
        await phone?.finishBackgroundDelivery()
    }

    func setReachable(_ value: Bool) { connection = value ? .reachable : .offline }
    func setRefreshing(_ value: Bool) { refreshing = value }

    @discardableResult
    func submit(_ action: WatchCommand.Action, replacing previous: UUID? = nil) -> Bool {
        guard let outbox, action.isValid else { return false }
        do {
            try outbox.enqueue(WatchCommand(action: action), replacing: previous)
            phone?.sendPending()
            return true
        } catch WatchOutbox.Failure.duplicate {
            problem = "This change is already waiting for iPhone."
        } catch WatchOutbox.Failure.invalid {
            problem = "This item changed. Refresh and check it again."
        } catch {
            problem = "Couldn’t save on this watch. Try again."
        }
        return false
    }

    func clear(_ id: UUID) {
        do { try outbox?.dismiss(id) }
        catch { problem = "Couldn’t clear this message." }
    }

    func received(_ message: WatchMessage) {
        guard let outbox else { return }
        do {
            switch message {
            case .agenda(let snapshot): try outbox.receive(snapshot)
            case .receipt(let receipt):
                if let entry = try outbox.receive(receipt), !entry.pending, !entry.needsAttention {
                    switch receipt.result {
                    case .completed: show("Completed")
                    case .scheduled: show("Reminder scheduled")
                    default: show("Saved on iPhone")
                    }
                }
            case .unavailable: show("Check Lists on iPhone")
            case .command, .refresh: return
            }
        } catch {
            problem = "Couldn’t update this watch. Refresh to try again."
        }
    }

    private func show(_ title: String) {
        statusTimer?.cancel()
        status = title
        statusTimer = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(3)) } catch { return }
            self?.status = nil
        }
    }

    #if DEBUG
    private static func example(now: Date = .now) -> WatchAgenda {
        let calendar = Calendar.current
        let start = calendar.startOfDay(for: now)
        func hour(_ value: Int) -> Date { calendar.date(byAdding: .hour, value: value, to: start) ?? now }
        let revision = Data(repeating: 42, count: 32).base64EncodedString()
        let rows = [
            WatchAgenda.Row(id: UUID(), kind: .task, title: "Book the ferry", list: "Travel",
                            start: hour(9), alert: true, revision: revision),
            .init(id: UUID(), kind: .event, title: "Team catch-up", list: "Work", start: hour(11),
                  end: hour(11).addingTimeInterval(1_800)),
            .init(id: UUID(), kind: .task, title: "Water the basil", list: "Home", start: hour(17),
                  repeats: true, revision: revision)
        ]
        return .init(generated: now, defaultList: "Inbox", groups: [
            .init(id: .today, rows: rows, omitted: 0),
            .init(id: .overdue, rows: [
                .init(id: UUID(), kind: .task, title: "Post the letter", list: "Inbox",
                      start: hour(-4), flagged: true, revision: revision)
            ], omitted: 0),
            .init(id: .next, rows: [
                .init(id: UUID(), kind: .event, title: "Day trip", list: "Travel",
                      start: hour(24), end: hour(48), allDay: true)
            ], omitted: 0),
            .init(id: .tasks, rows: [
                .init(id: UUID(), kind: .task, title: "Pack headphones", list: "Inbox", start: nil, revision: revision)
            ], omitted: 0)
        ])
    }
    #endif
}
