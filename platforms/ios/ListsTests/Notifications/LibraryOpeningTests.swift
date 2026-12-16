import SwiftUI
import Testing
import UIKit
@testable import Lists

@Suite(.serialized) @MainActor
struct LibraryOpeningTests {
    private actor SilentScheduler: NotificationScheduling {
        func schedule(_ item: Item) async {}
        func cancel(_ id: UUID) async {}
    }

    private func emptyStore(at root: URL) async throws -> ItemStore {
        let files = FileStore(root: root)
        try await files.ensureRoot()
        try await files.writeList(.makeInbox())
        return ItemStore(store: files, scheduler: SilentScheduler())
    }

    @Test func coldLaunchAndBackgroundWorkWaitForOneReadyStore() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("ColdLaunch-\(UUID())")
        defer { try? FileManager.default.removeItem(at: root) }
        let store = try await emptyStore(at: root)
        let entered = AsyncStream<Void>.makeStream(bufferingPolicy: .bufferingNewest(1))
        let resume = AsyncStream<Void>.makeStream(bufferingPolicy: .bufferingNewest(1))
        var calls = 0
        let library = ListsLibrary(store: store) {
            calls += 1
            entered.continuation.yield(())
            for await _ in resume.stream { break }
        }
        let foreground = Task { try await library.prepare() }
        for await _ in entered.stream { break }
        let concurrent = Task {
            try await library.prepare()
            return store.isLoaded && store.items.isEmpty
        }
        await Task.yield()
        #expect(!store.isLoaded)
        resume.continuation.finish()
        try await foreground.value
        let ready = try await concurrent.value
        #expect(ready && calls == 1)
        try await library.prepare()
        #expect(calls == 1 && store.lists.map(\.id) == [ItemList.inboxId])
        let item = Item(type: .note, title: "Welcome", listId: ItemList.inboxId)
        try await store.add(item)
        await library.handle(.open(item.id))
        #expect(library.openings.pending?.destination == .document(item.id, heading: nil))
    }

    @Test func aFailedCompletionGetsOneNoticeEvenAfterProcessTermination() throws {
        let suite = "ReminderNotice-\(UUID())"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let first = LibraryOpenings(defaults: defaults)
        let id = UUID()
        first.warn(.completionFailed(id))
        let second = LibraryOpenings(defaults: defaults)
        #expect(second.notice == .completionFailed(id))
        second.clearNotice()
        #expect(LibraryOpenings(defaults: defaults).notice == nil)
        second.warn(.snoozeFailed(id))
        let later = LibraryOpenings(defaults: defaults)
        #expect(later.notice == .snoozeFailed(id) && later.notice?.itemID == id)
        later.clearNotice()
        #expect(LibraryOpenings(defaults: defaults).notice == nil)
    }

    @Test func copyAsLinkWorksForHeadingsAndRejectsOtherIncomingCommands() throws {
        let board = UIPasteboard.withUniqueName()
        defer { UIPasteboard.remove(withName: board.name) }
        let id = UUID()
        let requests = LibraryOpenings()
        MarkdownClipboard.copyAppLink(to: id, heading: "日本語-café", pasteboard: board)
        let url = try #require(board.url)
        #expect(board.string == url.absoluteString)
        requests.open(url)
        let original = try #require(requests.pending)
        #expect(original.destination == .document(id, heading: "日本語-café"))
        for invalid in ["https://item/\(id)", "lists://item/\(id)?action=complete", "lists://item:12/\(id)",
                        "lists://user@item/\(id)", "lists://item//\(id)", "lists://item/\(id)/secret",
                        "lists://complete/\(id)", "lists://item/%2F\(id)", "lists://item/bogus",
                        "lists://item/\(id)#" + String(repeating: "a", count: 4097)] {
            requests.open(try #require(URL(string: invalid)))
            #expect(requests.pending == original)
        }
        let next = UUID()
        MarkdownClipboard.copyAppLink(to: next, pasteboard: board)
        requests.open(try #require(board.url))
        let replacement = try #require(requests.pending)
        #expect(requests.take(original.id) == nil)
        #expect(requests.take(replacement.id) == .document(next, heading: nil))
        #expect(requests.take(replacement.id) == nil && requests.pending == nil)
    }

    @Test func launchRoutesOnlyNavigateOrPrepareAnEmptyDraft() throws {
        let requests = LibraryOpenings()
        let expected: [ListsRoute: LibraryOpenings.Destination] = [
            .today: .page(.today), .calendar: .page(.calendar),
            .newTask: .capture(.task), .newNote: .capture(.note), .newEvent: .capture(.event)
        ]
        for route in ListsRoute.allCases {
            requests.open(route.url)
            let request = try #require(requests.pending)
            #expect(requests.take(request.id) == expected[route])
        }
        for invalid in ["lists://calendar?delete=all", "lists://today#action", "lists://new/task?title=Hello",
                        "lists://new/event/now", "lists://user@new/note", "lists://new:20/note",
                        "lists://new/note#fragment", "lists://new/%74ask", "lists://new/task/", "https://new/task"] {
            requests.open(try #require(URL(string: invalid)))
            #expect(requests.pending == nil)
        }
    }

    @Test func aSecondLaunchNeverReplacesAnUnsavedNote() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("DraftRoute-\(UUID())")
        defer { try? FileManager.default.removeItem(at: root) }
        let store = try await emptyStore(at: root)
        try await store.bootstrap()
        let requests = LibraryOpenings()
        let scene = try #require(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let previous = scene.windows.first(where: \.isKeyWindow)
        let window = UIWindow(windowScene: scene)
        let host = UIHostingController(rootView: SidebarView(store: store, calendarPreferences: CalendarPreferences())
            .environment(requests).environment(\.scenePhase, .active))
        window.rootViewController = host
        window.makeKeyAndVisible()
        defer {
            window.endEditing(true)
            host.dismiss(animated: false)
            window.isHidden = true
            window.rootViewController = nil
            previous?.makeKeyAndVisible()
        }
        let fieldID = UIDevice.current.userInterfaceIdiom == .phone ? "quickcapture.title" : "quickcapture.body"
        func editor(in view: UIView) -> UITextView? {
            if let field = view as? UITextView, field.accessibilityIdentifier == fieldID { return field }
            for child in view.subviews {
                if let target = editor(in: child) { return target }
            }
            return nil
        }
        // On Mac the draft can live in a separate sheet window.
        func draftEditor() -> UITextView? {
            guard let content = host.presentedViewController?.viewIfLoaded else { return nil }
            return editor(in: content)
        }
        requests.open(ListsRoute.newNote.url)
        for _ in 0..<80 where draftEditor() == nil { try await Task.sleep(for: .milliseconds(50)) }
        let input = try #require(draftEditor())
        let presented = try #require(host.presentedViewController)
        try await Task.sleep(for: .milliseconds(600))
        #expect(input.becomeFirstResponder())
        input.insertText("Keep this draft 🪴")
        requests.open(ListsRoute.newEvent.url)
        try await Task.sleep(for: .milliseconds(480))
        #expect(requests.pending?.destination == .capture(.event))
        #expect(host.presentedViewController === presented)
        #expect(draftEditor() === input)
        #expect(input.text == "Keep this draft 🪴")
        #expect(store.items.isEmpty)
        let pending = try #require(requests.pending)
        _ = requests.take(pending.id)
    }

    @Test func linkWaitsForAnOpenSheetAndThenReachesTheHeadingAndANestedPage() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("ExternalLink-\(UUID())")
        defer { try? FileManager.default.removeItem(at: root) }
        let store = try await emptyStore(at: root)
        try await store.bootstrap()
        let requests = LibraryOpenings()
        let paragraphs = String(repeating: "Some writing above the destination.\n\n", count: 70)
        let source = Item(type: .note, title: "Minutes", body: paragraphs + "## Decisions\n\nPrepare the report.",
                          listId: ItemList.inboxId)
        let other = Item(type: .note, title: "Report", body: "Findings.", listId: ItemList.inboxId)
        try await store.add(source)
        try await store.add(other)
        let scene = try #require(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let previous = scene.windows.first(where: \.isKeyWindow)
        let window = UIWindow(windowScene: scene)
        let host = UIHostingController(rootView: SidebarView(store: store, calendarPreferences: CalendarPreferences())
            .environment(requests).environment(\.scenePhase, .active))
        window.rootViewController = host
        window.makeKeyAndVisible()
        defer {
            host.dismiss(animated: false)
            window.isHidden = true
            window.rootViewController = nil
            previous?.makeKeyAndVisible()
        }
        let editing = UIViewController()
        editing.modalPresentationStyle = .pageSheet
        host.present(editing, animated: false)
        requests.open(DocumentMarkdownIndex.internalLinkURL(for: source.id, heading: "decisions"))
        try await Task.sleep(for: .milliseconds(400))
        #expect(host.presentedViewController === editing && requests.pending != nil)
        editing.dismiss(animated: false)

        @MainActor func editor(_ view: UIView, containing text: String) -> UITextView? {
            if let input = view as? UITextView, input.accessibilityIdentifier == "document.body",
               input.text?.contains(text) == true { return input }
            for child in view.subviews {
                if let match = editor(child, containing: text) { return match }
            }
            return nil
        }
        // Spatial presentations live in their own window. Follow the
        // presentation chain from the scene that received the request.
        @MainActor func currentEditor(_ text: String) -> UITextView? {
            var controller: UIViewController = host
            while let next = controller.presentedViewController {
                controller = next
            }
            guard let content = controller.viewIfLoaded, content.window != nil else { return nil }
            return editor(content, containing: text)
        }
        @MainActor func awaitEditor(_ text: String) async throws -> UITextView {
            for _ in 0..<80 {
                if let input = currentEditor(text) { return input }
                try await Task.sleep(for: .milliseconds(50))
            }
            return try #require(currentEditor(text))
        }
        let first = try await awaitEditor("Decisions")
        try await Task.sleep(for: .milliseconds(700))
        #expect(requests.pending == nil && !first.isFirstResponder)
        let scroll = try #require(first.enclosingDocumentScrollView)
        #expect(scroll.contentOffset.y > 600)
        #expect(first.becomeFirstResponder())
        first.selectedRange = NSRange(location: first.text.utf16.count, length: 0)
        first.insertText(" Saved.")
        requests.request(.document(other.id, heading: nil))
        _ = try await awaitEditor("Findings.")
        #expect(requests.pending == nil)
        try await store.flushPendingWrites()
        #expect(store.item(source.id)?.body.hasSuffix(" Saved.") == true)
        #expect(store.items.count == 2)
    }
}
