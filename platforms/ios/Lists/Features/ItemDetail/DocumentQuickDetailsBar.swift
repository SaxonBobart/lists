import UIKit
import Observation

// MARK: - Focus bridge

/// First-responder plumbing between the page's two UIKit text views. SwiftUI
/// focus state can't reach inside representables, so both register here and
/// the page drives focus through it.
@MainActor
@Observable
final class DocumentFocusBridge {
    @ObservationIgnored weak var titleView: UITextView?
    @ObservationIgnored weak var bodyView: UITextView?
    var endTableSelection: (() -> Void)?
    var focusTableCell: ((
        _ tableLocation: Int,
        _ address: MarkdownTableCellAddress,
        _ range: NSRange
    ) -> Void)?
    @ObservationIgnored var editingSelection: (() -> DocumentEditorFocusTarget?)?
    var copySelection: (() -> String?)?
    var replaceSource: ((String) -> Void)?
    var requestAttachment: (() -> Void)?
    @ObservationIgnored var attachmentMenu: (() -> UIMenu)?
    var canUndo = false
    var canRedo = false

    #if targetEnvironment(macCatalyst)
    var menuFindRequest: UUID?
    private(set) var formattingContext: MarkdownFormattingContext?

    private var formattingTarget: (EditorCoordinator, MarkdownFormattingContext)? {
        guard let bodyView, let coordinator = bodyView.delegate as? EditorCoordinator,
              let target = coordinator.activeFormattingTextView(),
              target.isFirstResponder, target.isEditable, target.markedTextRange == nil else { return nil }
        return (coordinator, target === bodyView ? .document : .tableCell)
    }

    func refreshFormattingContext() {
        let current = formattingTarget?.1
        if current != formattingContext { formattingContext = current }
    }

    func allowsMarkdown(_ action: ToolbarAction) -> Bool {
        switch formattingContext {
        case .document: true
        case .tableCell: action.isSupportedInTableCell
        case nil: false
        }
    }

    /// Check UIKit focus again. A command can arrive as the title, a cell,
    /// a menu or the inspector takes focus from the body.
    func applyMarkdown(_ action: ToolbarAction) {
        guard let (coordinator, current) = formattingTarget, current == formattingContext,
              allowsMarkdown(action), bodyView?.window?.isKeyWindow == true else { return }
        if action == .link {
            coordinator.requestDocumentLink()
        } else {
            coordinator.handleToolbarAction(action)
        }
    }
    #endif

    func replaceBody(_ source: String) { replaceSource?(source) }
    func undo() { bodyView?.undoManager?.undo(); refreshHistory() }
    func redo() { bodyView?.undoManager?.redo(); refreshHistory() }
    func refreshHistory() {
        canUndo = bodyView?.undoManager?.canUndo == true
        canRedo = bodyView?.undoManager?.canRedo == true
    }

    func focusTitle(range: NSRange? = nil) {
        guard let titleView, range.map({ Self.valid($0, in: titleView) }) ?? true else { return }
        titleView.becomeFirstResponder()
        if let range {
            titleView.selectedRange = range
        } else {
            let end = titleView.endOfDocument
            titleView.selectedTextRange = titleView.textRange(from: end, to: end)
        }
    }

    /// Return in the title hops into the body, caret at the start.
    func focusBody() {
        guard let bodyView else { return }
        bodyView.becomeFirstResponder()
        let start = bodyView.beginningOfDocument
        bodyView.selectedTextRange = bodyView.textRange(from: start, to: start)
    }

    func focusBody(range: NSRange) {
        guard let bodyView, Self.valid(range, in: bodyView) else { return }
        bodyView.becomeFirstResponder()
        bodyView.selectedRange = range
        if let storage = bodyView.textStorage as? MarkdownStyler {
            storage.cursorRange = range
        }
        DispatchQueue.main.async { [weak bodyView] in
            bodyView?.revealDocumentSelection()
        }
    }

    func revealFocusedSelection() {
        focusedEditor?.revealDocumentSelection()
    }

    func reloadFocusedInputViews() {
        focusedEditor?.reloadInputViews()
    }

    private var documentScroll: UIScrollView? {
        bodyView?.enclosingDocumentScrollView ?? titleView?.enclosingDocumentScrollView
    }

    var isEditingDocument: Bool {
        func hasInput(in view: UIView) -> Bool {
            if view.isFirstResponder && (view is UITextField || view is UITextView) { return true }
            return view.subviews.contains(where: { hasInput(in: $0) })
        }
        if let documentScroll { return hasInput(in: documentScroll) }
        return focusedEditor != nil
    }

    func owns(_ editor: UIView) -> Bool {
        if editor === titleView || editor === bodyView { return true }
        if let bodyView, editor.isDescendant(of: bodyView) { return true }
        guard let documentScroll else { return false }
        return editor.isDescendant(of: documentScroll)
    }

    private var focusedEditor: UITextView? {
        func focusedTextView(in view: UIView) -> UITextView? {
            if let textView = view as? UITextView, textView.isFirstResponder { return textView }
            return view.subviews.lazy.compactMap { focusedTextView(in: $0) }.first
        }
        for view in [titleView, bodyView].compactMap({ $0 }) {
            if let editor = focusedTextView(in: view) { return editor }
        }
        return nil
    }

    func focusEditor(_ target: DocumentEditorFocusTarget) {
        switch target {
        case .body(let range):
            focusBody(range: range)
        case .tableCell(let tableLocation, let address, let range):
            focusTableCell?(tableLocation, address, range)
        }
    }

    func currentCopySelection() -> String? {
        copySelection?()
    }

    enum EditingPosition: Equatable {
        case title(NSRange)
        case editor(DocumentEditorFocusTarget)
    }

    struct ReadingPosition: Equatable {
        let offsetFromTop: CGFloat
        let editing: EditingPosition?
    }

    func position() -> ReadingPosition {
        let scroll = bodyView?.enclosingDocumentScrollView
        let offset = (scroll?.contentOffset.y ?? 0) + (scroll?.adjustedContentInset.top ?? 0)
        let editing: EditingPosition?
        if let titleView, titleView.isFirstResponder {
            editing = .title(titleView.selectedRange)
        } else if let target = editingSelection?() {
            editing = .editor(target)
        } else if let bodyView, bodyView.isFirstResponder {
            editing = .editor(.body(bodyView.selectedRange))
        } else {
            editing = nil
        }
        return ReadingPosition(offsetFromTop: offset, editing: editing)
    }

    func restore(_ position: ReadingPosition) {
        if let scroll = bodyView?.enclosingDocumentScrollView {
            setOffset(position.offsetFromTop, in: scroll)
        }
        switch position.editing {
        case .title(let range): focusTitle(range: range)
        case .editor(let target): focusEditor(target)
        case nil: break
        }
    }

    /// Heading ranges include line endings and, for Setext, the underline.
    /// Jump to the first line and keep typing from replacing the heading.
    func jump(to target: DocumentOutlineTarget, editing: Bool) {
        switch target {
        case .title:
            if let scroll = bodyView?.enclosingDocumentScrollView { setOffset(0, in: scroll) }
            if editing { focusTitle() }
        case .body(let range):
            guard let bodyView, Self.valid(range, in: bodyView) else { return }
            if editing {
                let source = bodyView.textStorage.string as NSString
                var end = range.location
                source.getLineStart(nil, end: nil, contentsEnd: &end,
                                    for: NSRange(location: range.location, length: 0))
                focusBody(range: NSRange(location: end, length: 0))
            }
            scrollBody(range: range)
        }
    }

    func scrollBody(range: NSRange) {
        guard let bodyView, Self.valid(range, in: bodyView),
              let scroll = bodyView.enclosingDocumentScrollView,
              let start = bodyView.position(from: bodyView.beginningOfDocument, offset: range.location) else { return }
        scroll.layoutIfNeeded()
        bodyView.layoutIfNeeded()
        let caret = bodyView.caretRect(for: start)
        guard caret.minY.isFinite, caret.height > 0 else { return }
        setOffset(scroll.convert(caret, from: bodyView).minY - 16, in: scroll)
    }

    private func setOffset(_ offset: CGFloat, in scroll: UIScrollView) {
        scroll.layoutIfNeeded()
        let top = -scroll.adjustedContentInset.top
        let bottom = max(top, scroll.contentSize.height + scroll.adjustedContentInset.bottom - scroll.bounds.height)
        let y = min(bottom, max(top, top + offset))
        scroll.setContentOffset(CGPoint(x: scroll.contentOffset.x, y: y), animated: false)
    }

    private static func valid(_ range: NSRange, in editor: UITextView) -> Bool {
        let length = editor.textStorage.length
        return range.location >= 0 && range.location <= length &&
            range.length >= 0 && range.length <= length - range.location
    }

    func endEditing() {
        // Tags and native property inputs share this document's window but
        // are not the title/body text views tracked by the editor bridge.
        let documentWindow = titleView?.window ?? bodyView?.window
        endTableSelection?()
        if let storage = bodyView?.textStorage as? MarkdownStyler {
            storage.cursorRange = NSRange(location: NSNotFound, length: 0)
        }
        titleView?.resignFirstResponder()
        bodyView?.endEditing(true)
        bodyView?.resignFirstResponder()
        documentWindow?.endEditing(true)
    }
}
