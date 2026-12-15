import Foundation
import Testing
@testable import Lists

@MainActor struct WatchOutboxTests {
    private let root = FileManager.default.temporaryDirectory.appendingPathComponent("WatchOutbox-\(UUID())")
    private var url: URL { root.appendingPathComponent("watch.plist") }

    @Test func queuedCommandsSurviveRelaunchAndOnlyPhoneReceiptsFinishThem() throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let queue = try WatchOutbox(url: url)
        let task = WatchCommand(action: .task("Send the invoice"))
        let note = WatchCommand(action: .note("# Details\n\nCheck the address"))
        try queue.enqueue(task)
        try queue.enqueue(note)
        #expect(throws: WatchOutbox.Failure.self) { try queue.enqueue(task) }
        #expect(throws: WatchOutbox.Failure.self) { try queue.dismiss(task.id) }
        let restored = try WatchOutbox(url: url)
        #expect(restored.waiting == [task, note])
        try restored.receive(.init(id: task.id, result: .retry))
        #expect(restored.waiting == [task, note])
        try restored.receive(.init(id: note.id, result: .saved))
        #expect(restored.waiting == [task])
        #expect(try restored.receive(.init(id: note.id, result: .retry)) == nil)
        try restored.receive(.init(id: task.id, result: .saved))
        let finished = try WatchOutbox(url: url)
        #expect(finished.entries.isEmpty)
        #expect(finished.waiting.isEmpty)
    }

    @Test func mismatchedSuccessCannotSilentlyDeleteAQueuedEdit() throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let queue = try WatchOutbox(url: url)
        let command = WatchCommand(action: .reminder("Pick up the key", at: .now))
        try queue.enqueue(command)
        for result: WatchReceipt.Result in [.saved, .completed, .changed] {
            #expect(throws: WatchOutbox.Failure.self) {
                try queue.receive(.init(id: command.id, result: result))
            }
        }
        let restored = try WatchOutbox(url: url)
        #expect(restored.waiting == [command])
        try restored.receive(.init(id: command.id, result: .scheduled))
        #expect(restored.entries.isEmpty)
    }

    @Test func aFailedReminderCanBecomeATaskOnlyByExplicitChoice() throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let queue = try WatchOutbox(url: url)
        let original = WatchCommand(action: .reminder("Check the gate", at: .now))
        try queue.enqueue(original)
        let replacement = WatchCommand(action: .task("Check the gate"))
        #expect(throws: WatchOutbox.Failure.self) { try queue.enqueue(replacement, replacing: original.id) }
        try queue.receive(.init(id: original.id, result: .expired))
        #expect(queue.waiting.isEmpty && queue.entries.first?.needsAttention == true)
        #expect(throws: WatchOutbox.Failure.self) {
            try queue.enqueue(WatchCommand(action: .task("Something else")), replacing: original.id)
        }
        try queue.enqueue(replacement, replacing: original.id)
        let restored = try WatchOutbox(url: url)
        #expect(restored.waiting == [replacement])
        #expect(restored.entries.count == 1)
        #expect(try restored.receive(.init(id: original.id, result: .expired)) == nil)
        try restored.receive(.init(id: replacement.id, result: .saved))
        #expect(restored.entries.isEmpty)
    }

    @Test func choosingAnotherTimeKeepsTheTextAndReplacesOnlyARefusedReminder() throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let queue = try WatchOutbox(url: url)
        let original = WatchCommand(action: .reminder("Meet at the gate", at: .now))
        try queue.enqueue(original)
        try queue.receive(.init(id: original.id, result: .expired))
        #expect(throws: WatchOutbox.Failure.self) {
            try queue.enqueue(.init(action: .note("Meet at the gate")), replacing: original.id)
        }
        let replacement = WatchCommand(action: .reminder("Meet at the gate", at: .now.addingTimeInterval(3_600)))
        try queue.enqueue(replacement, replacing: original.id)
        let restored = try WatchOutbox(url: url)
        #expect(restored.waiting == [replacement])
        #expect(try restored.receive(.init(id: original.id, result: .scheduled)) == nil)
        #expect(restored.waiting == [replacement])
        try restored.receive(.init(id: replacement.id, result: .scheduled))
        #expect(restored.entries.isEmpty)
    }

    @Test func quietSummarizedUnconfirmedAndInterruptedSavesStayVisibleUntilAcknowledged() throws {
        defer { try? FileManager.default.removeItem(at: root) }
        for result: WatchReceipt.Result in [.quiet, .summarized, .unconfirmed, .checkPhone] {
            let queue = try WatchOutbox(url: url)
            let command = WatchCommand(action: .reminder("Read mail", at: .now))
            try queue.enqueue(command)
            try queue.receive(.init(id: command.id, result: result))
            let restored = try WatchOutbox(url: url)
            #expect(restored.entries.first?.result == result && restored.waiting.isEmpty)
            #expect(throws: WatchOutbox.Failure.self) {
                try restored.enqueue(.init(action: .task("Read mail")), replacing: command.id)
            }
            try restored.dismiss(command.id)
            #expect(restored.entries.isEmpty)
        }
    }

    @Test func completionsStayCheckedUntilANewerRevisionArrives() throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let queue = try WatchOutbox(url: url)
        let now = Date.now
        let revision = Data(count: 32).base64EncodedString()
        var row = WatchAgenda.Row(id: UUID(), kind: .task, title: "Return books", list: "Home",
                                  start: now, revision: revision)
        func agenda(_ time: Date) -> WatchAgenda {
            .init(generated: time, defaultList: "Home", groups: [.init(id: .today, rows: [row], omitted: 0)])
        }
        let initial = agenda(now)
        try queue.receive(initial)
        let action = WatchCommand.Action.complete(row.id, revision: revision)
        let command = WatchCommand(action: action)
        try queue.enqueue(command)
        #expect(queue.hasCompletion(for: row))
        #expect(throws: WatchOutbox.Failure.self) { try queue.enqueue(.init(action: action)) }
        try queue.receive(.init(id: command.id, result: .completed))
        let restored = try WatchOutbox(url: url)
        #expect(restored.waiting.isEmpty && restored.hasCompletion(for: row))
        row.revision = Data(repeating: 1, count: 32).base64EncodedString()
        let next = agenda(now.addingTimeInterval(1))
        try restored.receive(next)
        try restored.receive(initial)
        #expect(!restored.hasCompletion(for: row) && restored.agenda == next)
        #expect(throws: WatchOutbox.Failure.self) { try restored.enqueue(.init(action: action)) }
    }

    @Test func unwritableAndUnreadableJournalsNeverAcceptOrDropWork() throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let bytes = Data("Not a journal".utf8)
        let queue = try WatchOutbox(url: url)
        try bytes.write(to: root)
        #expect(throws: (any Error).self) { try queue.enqueue(.init(action: .task("Keep this"))) }
        #expect(queue.entries.isEmpty)
        #expect(throws: (any Error).self) { try WatchOutbox(url: root) }
        #expect(try Data(contentsOf: root) == bytes)
    }
}
