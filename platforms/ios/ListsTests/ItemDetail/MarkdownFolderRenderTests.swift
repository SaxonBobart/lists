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

    @Test func externalContentsPreviewsTheLinkedHeadingWithoutReplacingAnUnsavedEdit() async throws {
        let (root, folder, page) = try await fixture()
        defer { try? FileManager.default.removeItem(at: root) }
        let packing = "# Packing\n\n" + String(repeating: "- Rain jacket\n- Spare socks\n", count: 55)
            + "\n## Train\n\n- [ ] Ticket\n- [ ] Headphones\n"
        let linked = try await folder.create(in: ["Plans"], proposedName: "Packing.md", bytes: Data(packing.utf8))
        let draft = MarkdownSourceDraft(page)
        draft.text = page.source.text.replacingOccurrences(of: "Packing.md)", with: "Packing.md#train)")
            + "\n\n## Ferry\n\nCheck in at the terminal."
        let before = draft.text
        let index = await MarkdownSourceIndex.build(draft.text, file: page)
        let link = try #require(index.links.first)
        #expect(index.headings.map(\.title) == ["Saturday", "Ferry"])
        try await render(MarkdownSourceContents(folder: folder, file: page, text: draft.text) { _ in
            Issue.record("Opening Contents must not move the caret")
        }, name: "folder-contents", scheme: .light)
        try await render(NavigationStack {
            MarkdownFilePreview(folder: folder, link: link)
        }, name: "folder-link") { host in
            let preview = try #require(Self.source(in: host.view, identifier: "markdown.preview.text"))
            defer { preview.resignFirstResponder() }
            let location = (packing as NSString).range(of: "## Train").location
            #expect(preview.text == packing)
            #expect(!preview.isEditable && preview.isFindInteractionEnabled)
            #expect(preview.selectedRange == NSRange(location: location, length: 0))
            #if targetEnvironment(macCatalyst)
            // Keep native Find available while the menu bar is disabled.
            #expect(preview.isFirstResponder && !preview.isEditable)
            #else
            #expect(!preview.isFirstResponder)
            #endif
            #expect(preview.contentOffset.y > 0)
            let last = try #require(preview.position(from: preview.beginningOfDocument,
                                                      offset: (packing as NSString).range(of: "Headphones").location))
            #expect(preview.caretRect(for: last).maxY <= preview.bounds.maxY - preview.adjustedContentInset.bottom + 1)
        }
        #expect(draft.changed && draft.text == before)
        let original = try await folder.read(in: [], name: page.name)
        let related = try await folder.read(in: ["Plans"], name: linked.name)
        #expect(original.source.bytes == page.source.bytes)
        #expect(related.source.bytes == linked.source.bytes)
    }

    @Test func aShortLinkedFileMarksTheHeadingEvenWhenThereIsNoScrolling() async throws {
        let (root, folder, page) = try await fixture()
        defer { try? FileManager.default.removeItem(at: root) }
        let text = "# Packing\n\n- Rain jacket\n\n## Train\n\n- Ticket"
        _ = try await folder.create(in: ["Plans"], proposedName: "Packing.md", bytes: Data(text.utf8))
        let index = await MarkdownSourceIndex.build("[Packing](Plans/Packing.md#train)", file: page)
        let link = try #require(index.links.first)
        // The long preview above covers navigation. This one exercises the
        // unmoving page without sharing the Mac window’s navigation toolbar.
        try await render(MarkdownFilePreview(folder: folder, link: link),
                         name: "folder-landing", scheme: .light) { host in
            let input = try #require(Self.source(in: host.view, identifier: "markdown.preview.text"))
            defer { input.resignFirstResponder() }
            let marker = try #require(input.subviews.first { $0.accessibilityIdentifier == "markdown.heading.indicator" })
            let location = (text as NSString).range(of: "## Train").location
            let start = try #require(input.position(from: input.beginningOfDocument, offset: location))
            #expect(input.selectedRange == NSRange(location: location, length: 0))
            #expect(input.bounds.contains(marker.frame) && marker.frame.contains(input.caretRect(for: start).origin))
            #expect(input.text == text && !input.isEditable)
            #if !targetEnvironment(macCatalyst)
            #expect(!input.isFirstResponder)
            #endif
        }
    }

    @Test func editableHeadingJumpPlacesAnInsertionPointWithoutRaisingTheKeyboard() async throws {
        let (root, _, page) = try await fixture()
        defer { try? FileManager.default.removeItem(at: root) }
        let draft = MarkdownSourceDraft(page)
        draft.text += "\n\n" + String(repeating: "🚊\n", count: 100) + "\n## Train\n\nGet tickets."
        let before = draft.text
        let index = await MarkdownSourceIndex.build(before, file: page)
        let range = try #require(index.heading("train"))
        let focus = MarkdownSourceTextView.Focus()
        let text = Binding(get: { draft.text }, set: { draft.text = $0 })
        try await render(MarkdownSourceTextView(text: text, focus: focus), name: "folder-heading") { host in
            let input = try #require(Self.source(in: host.view))
            await focus.reveal(range)
            try await Task.sleep(for: .milliseconds(350))
            #expect(!input.isFirstResponder && input.contentOffset.y > 0)
            let body = try #require(input.position(from: input.beginningOfDocument,
                                                    offset: (before as NSString).range(of: "Get tickets.").location))
            #expect(input.caretRect(for: body).maxY <= input.bounds.maxY - input.adjustedContentInset.bottom + 1)
            #expect(input.selectedRange == NSRange(location: range.location, length: 0))
            let marker = try #require(input.subviews.first { $0.accessibilityIdentifier == "markdown.heading.indicator" })
            #expect(!marker.isUserInteractionEnabled && input.bounds.intersects(marker.frame))
            let start = try #require(input.selectedTextRange?.start)
            #expect(marker.frame.contains(input.caretRect(for: start).origin))
            #expect(input.becomeFirstResponder())
            input.selectedRange = NSRange(location: 0, length: 4)
            await focus.reveal(range)
            #expect(input.isFirstResponder && input.selectedRange.length == 0)
            input.insertText("Time to leave.\n\n")
            #expect(draft.text == (before as NSString).replacingCharacters(in: NSRange(location: range.location, length: 0),
                                                                         with: "Time to leave.\n\n"))
            #expect(!input.subviews.contains { $0.accessibilityIdentifier == "markdown.heading.indicator" })
            let position = input.selectedRange
            await focus.reveal(NSRange(location: NSNotFound, length: 0))
            #expect(input.selectedRange == position)
            input.resignFirstResponder()
        }
    }

    private static func source(in view: UIView, identifier: String = "markdown.source.text") -> UITextView? {
        if let input = view as? UITextView, input.accessibilityIdentifier == identifier { return input }
        for child in view.subviews {
            if let input = source(in: child, identifier: identifier) { return input }
        }
        return nil
    }
}
