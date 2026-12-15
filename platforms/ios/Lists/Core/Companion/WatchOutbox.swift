import Foundation
import Observation

/// The watch commits an edit locally before handing it to WatchConnectivity.
/// Delivery of a transfer alone doesn't say whether the library write succeeded.
@MainActor @Observable final class WatchOutbox {
    struct Entry: Codable, Identifiable, Equatable {
        let command: WatchCommand
        let title: String
        var result: WatchReceipt.Result?
        var id: UUID { command.id }
        var pending: Bool { result == nil || result == .retry }

        var canReplace: Bool {
            result == .notificationsOff || result == .noDestination || result == .expired
        }

        func canReplace(with action: WatchCommand.Action) -> Bool {
            guard canReplace, let text = command.action.captureText, text == action.captureText else { return false }
            switch (command.action, action) {
            case (.reminder, .task), (.reminder, .reminder): return true
            default: return command.action == action
            }
        }

        var needsAttention: Bool {
            switch result {
            case .saved, .completed, .scheduled, nil, .retry: false
            default: true
            }
        }
    }

    private struct State: Codable {
        let version: Int
        var agenda: WatchAgenda?
        var entries: [Entry] = []
        var completed: [UUID: String] = [:]
    }

    enum Failure: Error { case unreadable, invalid, duplicate, notReplaceable }
    private let url: URL
    private var state: State

    var agenda: WatchAgenda? { state.agenda }
    var entries: [Entry] { state.entries }
    var waiting: [WatchCommand] { state.entries.filter(\.pending).map(\.command) }

    init(url: URL) throws {
        self.url = url
        do {
            let restored = try PropertyListDecoder().decode(State.self, from: Data(contentsOf: url))
            guard restored.version == 1, Set(restored.entries.map(\.id)).count == restored.entries.count,
                  restored.entries.allSatisfy({ $0.command.isValid }) else { throw Failure.unreadable }
            state = restored
        } catch let error as CocoaError where error.code == .fileReadNoSuchFile {
            state = State(version: 1)
        }
    }

    func hasCompletion(for row: WatchAgenda.Row) -> Bool {
        guard let revision = row.revision else { return false }
        return state.completed[row.id] == revision || entries.contains {
            $0.pending && $0.command.action == .complete(row.id, revision: revision)
        }
    }

    func enqueue(_ command: WatchCommand, replacing previousID: UUID? = nil) throws {
        guard command.isValid else { throw Failure.invalid }
        guard !entries.contains(where: { $0.id == command.id }) else { throw Failure.duplicate }
        let title: String
        if case let .complete(id, revision) = command.action {
            guard let row = agenda?.row(id), row.revision == revision else { throw Failure.invalid }
            guard !hasCompletion(for: row) else { throw Failure.duplicate }
            title = row.title
        } else {
            title = String((command.action.captureText ?? "").prefix(120))
        }
        var next = state
        if let previousID {
            guard let entry = entries.first(where: { $0.id == previousID }),
                  entry.canReplace(with: command.action) else { throw Failure.notReplaceable }
            next.entries.removeAll { $0.id == previousID }
        }
        next.entries.append(Entry(command: command, title: title))
        try commit(next)
    }

    @discardableResult
    func receive(_ receipt: WatchReceipt) throws -> Entry? {
        guard let index = entries.firstIndex(where: { $0.id == receipt.id && $0.pending }) else { return nil }
        var next = state
        var entry = next.entries[index]
        guard receipt.applies(to: entry.command) else { throw Failure.invalid }
        entry.result = receipt.result
        if receipt.result == .completed, case let .complete(id, revision) = entry.command.action,
           next.agenda?.row(id)?.revision == revision {
            next.completed[id] = revision
        }
        if entry.needsAttention || entry.pending {
            next.entries[index] = entry
        } else {
            next.entries.remove(at: index)
        }
        try commit(next)
        return entry
    }

    func receive(_ agenda: WatchAgenda) throws {
        guard agenda.generated.timeIntervalSinceReferenceDate.isFinite,
              state.agenda.map({ $0.generated < agenda.generated }) ?? true else { return }
        var next = state
        next.agenda = agenda
        next.completed = next.completed.filter { agenda.row($0.key)?.revision == $0.value }
        try commit(next)
    }

    /// A queued transfer can't be reliably recalled. Only clear an entry
    /// after iPhone has given a definitive answer.
    func dismiss(_ id: UUID) throws {
        guard let entry = entries.first(where: { $0.id == id }), !entry.pending else {
            throw Failure.notReplaceable
        }
        var next = state
        next.entries.removeAll { $0.id == id }
        try commit(next)
    }

    private func commit(_ next: State) throws {
        let directory = url.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let encoder = PropertyListEncoder()
        encoder.outputFormat = .binary
        try encoder.encode(next).write(to: url, options: .atomic)
        state = next
    }
}
