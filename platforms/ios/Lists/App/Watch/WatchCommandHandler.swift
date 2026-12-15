import CryptoKit
import Foundation

/// The same command can arrive as an interactive message and as a queued
/// transfer. Coalesce concurrent calls and make the result survive relaunch.
@MainActor final class WatchCommandHandler {
    private let library: ListsLibrary
    private let captures: ShortcutLibrary
    private let journal: WatchReceiptJournal
    private var running: [UUID: (WatchCommand, Task<WatchReceipt, Never>)] = [:]

    init(library: ListsLibrary, captures: ShortcutLibrary, journalURL: URL) {
        self.library = library
        self.captures = captures
        journal = WatchReceiptJournal(url: journalURL)
    }

    func handle(_ command: WatchCommand, now: Date = .now) async -> WatchReceipt {
        let id = command.id
        guard command.isValid else { return .init(id: id, result: .invalid) }
        if let (active, task) = running[id] {
            guard active == command else { return .init(id: id, result: .checkPhone) }
            return await task.value
        }
        let task = Task {
            let outcome = await self.process(command, now: now)
            return WatchReceipt(id: id, result: outcome)
        }
        running[id] = (command, task)
        defer { running[id] = nil }
        return await task.value
    }

    private func process(_ command: WatchCommand, now: Date) async -> WatchReceipt.Result {
        do {
            if let previous = try await journal.begin(command, now: now) { return previous }
        } catch { return .retry }
        let outcome = await apply(command, now: now)
        do { try await journal.finish(command.id, result: outcome) }
        catch {
            // A successful save is final. If its receipt could not be committed,
            // the original intent still prevents reapplying the same command.
            if !outcome.succeeded { return .checkPhone }
        }
        return outcome
    }

    private func apply(_ command: WatchCommand, now: Date) async -> WatchReceipt.Result {
        do { try await library.prepare() } catch { return .retry }
        let store = library.store
        guard store.isLoaded, store.loadIssues.isEmpty,
              !store.hasPendingDeletionRecovery, !store.hasPendingRestoreRecovery else { return .retry }
        let capture: ShortcutLibrary.Capture
        switch command.action {
        case .complete(let id, let revision):
            do {
                try await store.completeIfUnchanged(id, revision: revision)
                return .completed
            } catch is ItemCompletionChange.Unavailable {
                return .changed
            } catch is ItemStore.MutationConflictError {
                return .changed
            } catch { return .retry }
        case .note(let text):
            capture = .init(kind: .note, title: "", body: text)
        case .task(let title):
            capture = .init(kind: .task(due: nil), title: title)
        case .reminder(let title, let time):
            capture = .init(kind: .reminder(at: time), title: title)
        case .event(let title, let start, let end):
            capture = .init(kind: .event(start: start, end: end), title: title)
        }
        // A durable capture uses the command ID, including after a cold start.
        guard store.item(command.id) == nil else { return .checkPhone }
        do {
            let saved = try await captures.save(capture, now: now, itemID: command.id)
            switch saved.delivery {
            case .none: return .saved
            case .scheduled: return .scheduled
            case .quiet: return .quiet
            case .summarized: return .summarized
            case .unconfirmed: return .unconfirmed
            }
        } catch let failure as ShortcutLibrary.Failure {
            switch failure {
            case .invalidTitle, .endedBeforeStart: return .invalid
            case .pastReminder: return .expired
            case .notificationsOff: return .notificationsOff
            case .noDestination: return .noDestination
            case .cannotRead, .cannotSave: return .retry
            }
        } catch { return .retry }
    }
}

/// Write a reservation before mutating the library. An interrupted write
/// is ambiguous, so ask the user to check the phone instead of replaying it.
/// Only IDs, digests, dates and result codes are retained here.
private actor WatchReceiptJournal {
    private struct Record: Codable {
        let created: Date
        let fingerprint: Data
        var result: WatchReceipt.Result
    }

    private let url: URL
    private var records: [UUID: Record]?
    private static let lifetime: TimeInterval = 30 * 24 * 60 * 60

    init(url: URL) { self.url = url }

    func begin(_ command: WatchCommand, now: Date) throws -> WatchReceipt.Result? {
        let since = now.addingTimeInterval(-Self.lifetime)
        guard command.created >= since, command.created <= now.addingTimeInterval(300) else { return .checkPhone }
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        let fingerprint = Data(SHA256.hash(data: try encoder.encode(command)))
        var current = try load()
        if let existing = current[command.id] {
            return existing.fingerprint == fingerprint ? existing.result : .checkPhone
        }
        current = current.filter { $0.value.created >= since }
        current[command.id] = .init(created: command.created, fingerprint: fingerprint, result: .checkPhone)
        try commit(current)
        return nil
    }

    func finish(_ id: UUID, result: WatchReceipt.Result) throws {
        var current = try load()
        if result == .retry { current.removeValue(forKey: id) }
        else { current[id]?.result = result }
        try commit(current)
    }

    private func load() throws -> [UUID: Record] {
        if let records { return records }
        do { return try PropertyListDecoder().decode([UUID: Record].self, from: Data(contentsOf: url)) }
        catch let error as CocoaError where error.code == .fileReadNoSuchFile { return [:] }
    }

    private func commit(_ current: [UUID: Record]) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let encoder = PropertyListEncoder()
        encoder.outputFormat = .binary
        try encoder.encode(current).write(to: url, options: .atomic)
        records = current
    }
}
