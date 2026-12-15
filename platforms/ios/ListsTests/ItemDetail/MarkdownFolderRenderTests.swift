import SwiftUI
import Testing
@testable import Lists

@MainActor @Suite(.serialized)
struct MarkdownFolderRenderTests: HostedViewTests {
    private func fixture() async throws -> (URL, MarkdownFolder, MarkdownFolder.Document) {
        let manager = FileManager.default
        let root = manager.temporaryDirectory.appendingPathComponent("MarkdownFolder-\(UUID())")
        let directory = root.appendingPathComponent("Travel")
        try manager.createDirectory(at: directory.appendingPathComponent("Plans"), withIntermediateDirectories: true)
        let folder = MarkdownFolder(url: directory)
        let source = """
        ---
        status: planned
        ---

        # Saturday

        - [x] Check train times
        - [ ] Book ferry

        [Packing](Plans/Packing.md)
        """
        let page = try await folder.create(in: [], proposedName: "Itinerary", bytes: Data(source.utf8))
        _ = try await folder.create(in: [], proposedName: "Timetable.md", bytes: Data())
        return (root, folder, page)
    }

    @Test func browserAndEditableFileStayOutsideThePrivateLibrary() async throws {
        let (root, folder, page) = try await fixture()
        defer { try? FileManager.default.removeItem(at: root) }
        let store = try await TestStore.seeded()
        let original = store.items
        try await render(MarkdownFolderBrowser(session: MarkdownFolderSession(folder: folder), store: store) { _ in Issue.record("Unexpected import") },
                         name: "folder-browser", scheme: .light)
        try await render(NavigationStack {
            MarkdownSourceEditor(folder: folder, draft: MarkdownSourceDraft(page), store: store, onClose: {}) { _ in Issue.record("Unexpected import") }
        }, name: "folder-editor") { host in
            let input = try #require(Self.source(in: host.view))
            #expect(input.text == page.source.text)
            #expect(input.isEditable && input.isFindInteractionEnabled)
            #expect(input.smartQuotesType == .no && input.smartDashesType == .no)
            #expect(input.becomeFirstResponder())
            let original = try #require(input.text)
            let range = (original as NSString).range(of: "Book ferry")
            input.selectedRange = range
            input.insertText("Choose a seat 🎟️")
            let modified = (original as NSString).replacingCharacters(in: range, with: "Choose a seat 🎟️")
            try await Task.sleep(for: .milliseconds(280))
            #expect(input.text == modified)
            #expect(input.selectedRange.location == range.location + "Choose a seat 🎟️".utf16.count)
            #expect(input.isFirstResponder)
            let undo = try #require(input.undoManager)
            #expect(undo.canUndo)
            undo.undo()
            #expect(input.text == original)
            undo.redo()
            #expect(input.text == modified)
            input.resignFirstResponder()
            let current = try await folder.read(in: [], name: page.name)
            #expect(current.source.bytes == page.source.bytes)
        }
        #expect(store.items == original)
    }

    @Test func newFolderOpensOnceAndLateProviderRepliesDoNotStealNavigation() async throws {
        let (root, folder, page) = try await fixture()
        defer { try? FileManager.default.removeItem(at: root) }
        let store = try await TestStore.seeded()
        let original = store.items
        let session = MarkdownFolderSession(folder: folder)
        let added = try await folder.createFolder(in: [], proposedName: "Bookings")
        session.enterCreatedFolder(added)
        session.enterCreatedFolder(added)
        session.open(page)
        #expect(session.path == [.directory(added)] && session.draft == nil)
        try await render(MarkdownFolderBrowser(session: session, store: store) { _ in Issue.record("Unexpected import") },
                         name: "folder-new")
        let nested = try await folder.createFolder(in: added, proposedName: "Weekends")
        session.navigate(to: [])
        session.enterCreatedFolder(nested)
        #expect(session.path.isEmpty && store.items == original)
    }

    @Test func nestedEditorSurvivesADismissalAndReturnsToTheParentOnlyAfterASafeExit() async throws {
        let (root, folder, _) = try await fixture()
        defer { try? FileManager.default.removeItem(at: root) }
        let session = MarkdownFolderSession(folder: folder)
        let parent: MarkdownFolderSession.Step = .directory(["Plans"])
        let page = try await folder.create(in: ["Plans"], proposedName: "Packing", bytes: Data("Hat".utf8))
        session.navigate(to: [parent])
        session.open(page)
        #expect(session.path == [parent, .file])
        let draft = try #require(session.draft)
        draft.text += " and water"
        session.navigate(to: [])
        #expect(session.path == [parent, .file])
        #expect(draft.closing)
        draft.closing = false
        #expect(session.retainEditorIfNeeded())
        #expect(session.draft === draft)
        #expect(draft.closing && draft.text == "Hat and water")
        draft.closing = false
        draft.working = true
        draft.document = try await folder.save(draft.text, over: draft.document)
        #expect(session.retainEditorIfNeeded() && !draft.closing)
        draft.working = false
        #expect(!session.retainEditorIfNeeded())
        session.closeFile()
        #expect(session.path == [parent])
        #expect(session.draft == nil)
        let saved = try await folder.read(in: ["Plans"], name: page.name)
        #expect(saved.source.text == "Hat and water")
        session.open(saved)
        session.navigate(to: [parent])
        #expect(session.draft == nil)
    }

    @Test func onlyANewlyCreatedFileRequestsTheKeyboardOnce() async throws {
        let (root, folder, _) = try await fixture()
        defer { try? FileManager.default.removeItem(at: root) }
        let session = MarkdownFolderSession(folder: folder)
        let store = try await TestStore.seeded()
        let page = try await folder.create(in: [], proposedName: "Guide", bytes: Data())
        session.open(page, created: true)
        let draft = try #require(session.draft)
        try await render(NavigationStack {
            MarkdownSourceEditor(folder: folder, draft: draft, store: store, onClose: {}) { _ in Issue.record("Unexpected import") }
        }, name: "folder-new-file") { host in
            let input = try #require(Self.source(in: host.view))
            #expect(input.isFirstResponder)
            #expect(!draft.focusOnOpen)
            input.insertText("# Weekend\n\n- [ ] Check train times")
            #expect(draft.changed && draft.text == "# Weekend\n\n- [ ] Check train times")
            input.resignFirstResponder()
        }
        let untouched = try await folder.read(in: [], name: page.name)
        #expect(untouched.source.text.isEmpty)
        session.closeFile()
        session.open(untouched)
        let reopened = try #require(session.draft)
        #expect(!reopened.focusOnOpen)
        try await render(NavigationStack {
            MarkdownSourceEditor(folder: folder, draft: reopened, store: store, onClose: {}) { _ in Issue.record("Unexpected import") }
        }, name: "folder-reopen") { host in
            let input = try #require(Self.source(in: host.view))
            #expect(!input.isFirstResponder)
        }
    }

    @Test func versionReviewInitiallyShowsTheReadOnlyFolderFile() async throws {
        let (root, _, page) = try await fixture()
        defer { try? FileManager.default.removeItem(at: root) }
        try await render(MarkdownVersionReview(file: page, draft: "My edits") { _ in Issue.record("Unrequested choice") },
                         name: "folder-versions", width: 375, size: .accessibility1, scheme: .light) { host in
            let input = try #require(Self.source(in: host.view))
            #expect(!input.isEditable && input.text == page.source.text)
        }
    }

    private static func source(in view: UIView) -> UITextView? {
        if let input = view as? UITextView, input.accessibilityIdentifier == "markdown.source.text" { return input }
        for child in view.subviews {
            if let input = source(in: child) { return input }
        }
        return nil
    }
}
