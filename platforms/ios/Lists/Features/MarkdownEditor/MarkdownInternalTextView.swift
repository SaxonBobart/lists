import UIKit

/// Receives Tab / Shift+Tab requests from `MarkdownInternalTextView`.
/// The coordinator in `MarkdownTextView` adopts this to indent or
/// outdent the line under the cursor. `@MainActor` because every
/// implementation touches UIKit state (`UITextView.selectedRange`,
/// `textStorage`).
@MainActor
protocol MarkdownIndentDelegate: AnyObject {
    func markdownTextView(_ textView: UITextView, didRequestIndent outdent: Bool)
}

/// Delegate for paste interception. Returning `true` signals the
/// delegate fully handled the paste (smart pasteboard resolution via
/// `PasteHandler` + URL / image conversions). Returning `false` falls
/// through to UIKit's default paste.
@MainActor
protocol MarkdownPasteDelegate: AnyObject {
    func markdownTextViewDidRequestPaste(_ textView: UITextView) -> Bool
}

/// Receives Up / Down arrow requests so the coordinator can drive
/// content-column tracking (`CursorSnapping.move`) instead of UIKit's
/// default geometric tracker — which can't see through zero-width
/// marker glyphs and lands the caret in the phantom marker zone of
/// the destination line.
@MainActor
protocol MarkdownArrowDelegate: AnyObject {
    func markdownTextView(_ textView: UITextView, didRequestVerticalMove direction: MoveDirection)
}

/// Receives document-level hardware keyboard commands that mirror visible
/// Markdown toolbar actions.
@MainActor
protocol MarkdownCommandDelegate: AnyObject {
    func markdownTextViewDidRequestLink(_ textView: UITextView)
    func markdownTextViewDidRequestTable(_ textView: UITextView)
}

@MainActor private func containsFocusedTextEditor(_ view: UIView) -> Bool {
    (view is UITextView && view.isFirstResponder) || view.subviews.contains(where: containsFocusedTextEditor)
}

extension UITextView {
    /// The title, body and table cells share one editing session in this window.
    var isMarkdownEditingActive: Bool { isFirstResponder || window.map(containsFocusedTextEditor) == true }
}

/// `UITextView` subclass that surfaces Tab and Shift+Tab as key
/// commands so a hardware keyboard (or the simulator's host
/// keyboard) can drive list indent / outdent. Soft-keyboard users
/// reach the same delegate methods via the toolbar buttons wired by
/// `MarkdownTextView`. Also routes `paste(_:)` through
/// `MarkdownPasteDelegate` so the coordinator can normalise
/// pasteboard content via `PasteHandler.normalize`.
final class MarkdownInternalTextView: ListsEditingTextView {
    weak var codeCompletion: MarkdownCodeCompletionController?
    weak var indentDelegate: MarkdownIndentDelegate?
    weak var markdownPasteDelegate: MarkdownPasteDelegate?
    weak var arrowDelegate: MarkdownArrowDelegate?
    weak var commandDelegate: MarkdownCommandDelegate?
    var onRequestTags: (() -> Void)?
    var tableControlsLayoutHandler: ((MarkdownInternalTextView) -> Void)?
    private var lastStyledContainerWidth: CGFloat = 0
    /// The live table overlay is an atomic document block. Location-driven
    /// cursor gestures (including the keyboard's space-bar trackpad) must
    /// never expose positions in its hidden pipe-table source.
    private var atomicTableCaretBoundaryLocation: Int?

    override init(frame: CGRect, textContainer: NSTextContainer?) {
        super.init(frame: frame, textContainer: textContainer)
        registerForPreferredContentSizeChanges()
        stopAutomaticKeyboardReveal()
    }

    required init?(coder: NSCoder) {
        super.init(coder: coder)
        registerForPreferredContentSizeChanges()
        stopAutomaticKeyboardReveal()
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        stopAutomaticKeyboardReveal()
    }

    /// UITextView scrolls its own selection into view on every keyboard
    /// did-show, even when it is not the first responder. When a table cell
    /// gives up focus (selecting a row or column), the keyboard re-settles
    /// and that would jump the document to this view's parked caret —
    /// usually the very top. The document reveals the focused editor itself
    /// (`revealDocumentSelection`), so the automatic reveal is only harmful.
    private func stopAutomaticKeyboardReveal() {
        NotificationCenter.default.removeObserver(
            self,
            name: UIResponder.keyboardDidShowNotification,
            object: nil
        )
    }

    private func isEditorControl(_ view: UIView) -> Bool {
        guard let id = view.accessibilityIdentifier else { return false }
        return id.hasPrefix("markdown.table.") || id.hasPrefix("markdown.media.overlay.")
            || id.hasPrefix("markdown.preview.overlay.") || id == "markdown.code.languages"
    }

    override func point(inside point: CGPoint, with event: UIEvent?) -> Bool {
        if super.point(inside: point, with: event) {
            return true
        }
        return subviews.contains { subview in
            guard isEditorControl(subview) else {
                return false
            }
            return subview.point(inside: subview.convert(point, from: self), with: event)
        }
    }

    override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
        // UITextView resolves touches in its private text-selection hierarchy
        // before ordinary out-of-bounds subviews. Table handles intentionally
        // float beyond the text/table rect, so route table overlays first once
        // `point(inside:)` has admitted that extended region.
        for subview in subviews.reversed()
        where isEditorControl(subview) {
            let tablePoint = subview.convert(point, from: self)
            guard subview.point(inside: tablePoint, with: event) else { continue }
            if let tableHit = subview.hitTest(tablePoint, with: event) {
                return tableHit
            }
        }
        return super.hitTest(point, with: event)
    }

    override var keyCommands: [UIKeyCommand]? {
        if let codeCompletion, codeCompletion.isVisible {
            var commands = [
                UIKeyCommand(input: UIKeyCommand.inputUpArrow, modifierFlags: [], action: #selector(completionUp)),
                UIKeyCommand(input: UIKeyCommand.inputDownArrow, modifierFlags: [], action: #selector(completionDown)),
                UIKeyCommand(input: UIKeyCommand.inputEscape, modifierFlags: [], action: #selector(completionDismiss))
            ]
            if codeCompletion.selectedIndex != nil {
                commands.append(UIKeyCommand(input: "\r", modifierFlags: [], action: #selector(completionAccept)))
                commands.append(UIKeyCommand(input: "\t", modifierFlags: [], action: #selector(completionAccept)))
            }
            for command in commands { command.wantsPriorityOverSystemBehavior = true }
            return commands
        }
        var commands = [
            UIKeyCommand(input: "\t", modifierFlags: [], action: #selector(handleTab)),
            UIKeyCommand(input: "\t", modifierFlags: [.shift], action: #selector(handleShiftTab)),
            UIKeyCommand(input: "k", modifierFlags: [.command], action: #selector(handleLinkCommand)),
            UIKeyCommand(input: "t", modifierFlags: [.command, .alternate], action: #selector(handleTableCommand))
        ]
        commands[2].discoverabilityTitle = "Add Link"
        commands[3].discoverabilityTitle = "Insert Table"
        if onRequestTags != nil, markedTextRange == nil {
            let tags = UIKeyCommand(input: "t", modifierFlags: [.command, .shift], action: #selector(handleTagCommand))
            tags.discoverabilityTitle = "Edit Tags"
            commands.append(tags)
        }
        // Only single-line marker transitions need source-column tracking.
        // UIKit must own ordinary prose and wrapped visual-line movement.
        if usesContentColumnNavigation(.up) {
            commands.append(UIKeyCommand(input: UIKeyCommand.inputUpArrow, modifierFlags: [], action: #selector(handleUpArrow)))
        }
        if usesContentColumnNavigation(.down) {
            commands.append(UIKeyCommand(input: UIKeyCommand.inputDownArrow, modifierFlags: [], action: #selector(handleDownArrow)))
        }
        return commands
    }

    private func usesContentColumnNavigation(_ direction: MoveDirection) -> Bool {
        guard selectedRange.length == 0,
              let storage = textStorage as? MarkdownStyler,
              storage.mode == .live,
              !EditorCoordinator.isLiteralBlock(at: selectedRange.location, in: storage) else { return false }
        let source = storage.string as NSString
        guard selectedRange.location <= source.length else { return false }
        let current = source.lineRange(for: selectedRange)
        guard ListMarker.detect(in: MarkdownSyntax.lineContent(in: source, range: current)) != nil else { return false }
        let adjacent: NSRange
        if direction == .up, current.location > 0 {
            adjacent = source.lineRange(for: NSRange(location: current.location - 1, length: 0))
        } else if direction == .down, NSMaxRange(current) < source.length {
            adjacent = source.lineRange(for: NSRange(location: NSMaxRange(current), length: 0))
        } else {
            return false
        }
        guard !EditorCoordinator.isLiteralBlock(at: adjacent.location, in: storage) else { return false }
        layoutManager.ensureLayout(for: textContainer)
        for range in [current, adjacent] {
            let glyphs = layoutManager.glyphRange(forCharacterRange: range, actualCharacterRange: nil)
            var fragments = 0
            layoutManager.enumerateLineFragments(forGlyphRange: glyphs) { _, _, _, _, stop in
                fragments += 1
                if fragments > 1 { stop.pointee = true }
            }
            if fragments > 1 { return false }
        }
        return true
    }

    @objc private func completionUp() { codeCompletion?.move(-1) }
    @objc private func completionDown() { codeCompletion?.move(1) }
    @objc private func completionAccept() { codeCompletion?.accept() }
    @objc private func completionDismiss() { codeCompletion?.dismiss() }

    @objc private func handleTab() {
        indentDelegate?.markdownTextView(self, didRequestIndent: false)
    }

    @objc private func handleShiftTab() {
        indentDelegate?.markdownTextView(self, didRequestIndent: true)
    }

    @objc private func handleUpArrow() {
        arrowDelegate?.markdownTextView(self, didRequestVerticalMove: .up)
    }

    @objc private func handleDownArrow() {
        arrowDelegate?.markdownTextView(self, didRequestVerticalMove: .down)
    }

    @objc private func handleLinkCommand() {
        commandDelegate?.markdownTextViewDidRequestLink(self)
    }

    @objc private func handleTagCommand() {
        guard markedTextRange == nil else { return }
        onRequestTags?()
    }

    @objc private func handleTableCommand() {
        commandDelegate?.markdownTextViewDidRequestTable(self)
    }

    override func paste(_ sender: Any?) {
        if markdownPasteDelegate?.markdownTextViewDidRequestPaste(self) == true {
            return
        }
        super.paste(sender)
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let width = textContainer.size.width
        if width > 1, abs(width - lastStyledContainerWidth) > 0.5 {
            lastStyledContainerWidth = width
            (textStorage as? MarkdownStyler)?.invalidateLayoutDependentStyling()
        }
        tableControlsLayoutHandler?(self)
    }

    private func registerForPreferredContentSizeChanges() {
        registerForTraitChanges([UITraitPreferredContentSizeCategory.self]) {
            (self: Self, _: UITraitCollection) in
            MarkdownTypingStyle.apply(to: self)
            if let storage = self.textStorage as? MarkdownStyler {
                storage.previewMetrics = PreviewRowMetrics(traits: self.traitCollection)
                storage.invalidateLayoutDependentStyling()
            }
            self.invalidateIntrinsicContentSize()
            self.setNeedsLayout()
            self.tableControlsLayoutHandler?(self)
        }
    }

    override func closestPosition(to point: CGPoint) -> UITextPosition? {
        guard let proposed = super.closestPosition(to: point) else { return nil }
        return atomicRenderedPosition(for: atomicTablePosition(for: proposed, closestTo: point), closestTo: point)
    }

    override func closestPosition(
        to point: CGPoint,
        within range: UITextRange
    ) -> UITextPosition? {
        guard let proposed = super.closestPosition(to: point, within: range) else {
            return nil
        }
        return atomicRenderedPosition(for: atomicTablePosition(for: proposed, closestTo: point), closestTo: point)
    }

    override func caretRect(for position: UITextPosition) -> CGRect {
        var rect = super.caretRect(for: position)
        let location = offset(from: beginningOfDocument, to: position)
        guard location >= 0,
              let storage = textStorage as? MarkdownStyler,
              storage.mode == .live else {
            return rect
        }
        for ref in MarkdownAttachmentEditing.blocks(in: storage.string) {
            guard location == ref.range.location || location == NSMaxRange(ref.range), let block = attachmentRect(for: ref) else { continue }
            return CGRect(x: location == ref.range.location ? block.minX : block.maxX - 2, y: block.minY, width: 2, height: block.height)
        }
        if let span = MarkdownRenderedSource.spans(in: storage.string).first(where: {
            $0.kind != "inline" && NSMaxRange($0.range) == location && $0.isEditing(storage.cursorRange)
        }), let preview = syntaxPreviewRect(for: span) {
            return CGRect(x: preview.maxX - 2, y: preview.minY, width: 2, height: preview.height)
        }
        if let span = MarkdownRenderedSource.spans(in: storage.string).first(where: {
            $0.kind != "inline" && $0.isEditing(storage.cursorRange) && location >= $0.range.location && location < NSMaxRange($0.range)
        }) {
            let index = min(location, NSMaxRange(span.range) - 1)
            let glyph = layoutManager.glyphIndexForCharacter(at: index)
            let line = layoutManager.lineFragmentRect(forGlyphAt: glyph, effectiveRange: nil)
            let font = storage.attribute(.font, at: index, effectiveRange: nil) as? UIFont ?? .preferredFont(forTextStyle: .body)
            rect.origin.y = textContainerInset.top + line.minY + layoutManager.location(forGlyphAt: glyph).y - font.ascender
            rect.size = CGSize(width: max(2, rect.width), height: font.lineHeight)
            return rect
        }
        let bodyHeight = UIFont.preferredFont(forTextStyle: .body).lineHeight
        if rect.height < bodyHeight {
            rect.origin.y -= (bodyHeight - rect.height) / 2
            rect.size.height = bodyHeight
        }
        rect.size.width = max(2, rect.width)
        guard let table = MarkdownTableParser.tables(in: storage.string).first(where: {
            location == $0.fullRange.location || location == NSMaxRange($0.fullRange)
        }), let tableRect = tableBlockRect(for: table) else { return rect }
        // A normalized table followed by content owns a genuine empty
        // paragraph. Its sole insertion position is numerically identical to
        // the table's end, so do not replace that paragraph's normal caret
        // with the atomic table boundary caret.
        if location == NSMaxRange(table.fullRange) {
            let ns = storage.string as NSString
            if location < ns.length,
               ns.character(at: location) == 0x0A,
               atomicTableCaretBoundaryLocation != location {
                return rect
            }
        }
        rect.origin.x = location == table.fullRange.location
            ? tableRect.minX
            : tableRect.maxX - max(2, rect.width)
        rect.origin.y = tableRect.minY
        rect.size.height = tableRect.height
        return rect
    }

    private func atomicRenderedPosition(for proposed: UITextPosition, closestTo point: CGPoint) -> UITextPosition {
        guard let storage = textStorage as? MarkdownStyler, storage.mode == .live else { return proposed }
        let location = offset(from: beginningOfDocument, to: proposed)
        for span in MarkdownRenderedSource.spans(in: storage.string) where span.kind != "inline" && storage.renderedImage(at: span.range.location) != nil {
            guard let rect = syntaxPreviewRect(for: span), NSLocationInRange(location, span.range) || rect.contains(point) else { continue }
            let boundary = point.x < rect.midX ? span.range.location : NSMaxRange(span.range)
            return position(from: beginningOfDocument, offset: boundary) ?? proposed
        }
        for ref in MarkdownAttachmentEditing.blocks(in: storage.string) {
            guard let rect = attachmentRect(for: ref) else { continue }
            guard NSLocationInRange(location, ref.range) || rect.contains(point) else { continue }
            let boundary = point.x < rect.midX ? ref.range.location : NSMaxRange(ref.range)
            return position(from: beginningOfDocument, offset: boundary) ?? proposed
        }
        return proposed
    }

    func attachmentRect(for reference: MarkdownMediaReference) -> CGRect? {
        guard let storage = textStorage as? MarkdownStyler,
              let height = storage.mediaHeight(at: reference.range.location) else { return nil }
        layoutManager.ensureLayout(for: textContainer)
        let glyph = layoutManager.glyphIndexForCharacter(at: reference.range.location)
        let line = layoutManager.lineFragmentRect(forGlyphAt: glyph, effectiveRange: nil)
        return CGRect(x: textContainerInset.left, y: line.minY + textContainerInset.top + 4,
                      width: bounds.width - textContainerInset.left - textContainerInset.right, height: height - 8)
    }

    func syntaxPreviewRect(for span: MarkdownRenderedSource) -> CGRect? {
        guard let storage = textStorage as? MarkdownStyler, span.range.length > 0 else { return nil }
        layoutManager.ensureLayout(for: textContainer)
        let activeHeight = storage.syntaxPreviewHeights[span.range.location]
        let index = activeHeight == nil ? span.range.location : NSMaxRange(span.range) - 1
        let glyph = layoutManager.glyphIndexForCharacter(at: index)
        let line = layoutManager.lineFragmentRect(forGlyphAt: glyph, effectiveRange: nil)
        let height = activeHeight ?? storage.renderedImage(at: span.range.location)?.image.size.height ?? 32
        // TextKit may include paragraph spacing in the line fragment. Anchor to
        // the closing delimiter baseline, not maxY, to avoid counting the reserved gap twice.
        let font = storage.attribute(.font, at: index, effectiveRange: nil) as? UIFont ?? .preferredFont(forTextStyle: .body)
        let baseline = line.minY + layoutManager.location(forGlyphAt: glyph).y
        let y = activeHeight == nil ? line.minY : baseline - font.descender + 8
        return CGRect(x: textContainerInset.left, y: y + textContainerInset.top,
                      width: bounds.width - textContainerInset.left - textContainerInset.right, height: height)
    }

    private func atomicTablePosition(
        for proposed: UITextPosition,
        closestTo point: CGPoint
    ) -> UITextPosition {
        let location = offset(from: beginningOfDocument, to: proposed)
        guard location >= 0,
              let storage = textStorage as? MarkdownStyler,
              storage.mode == .live,
              let table = MarkdownTableParser.table(
                strictlyContaining: location,
                in: storage.string
              ),
              let tableRect = tableBlockRect(for: table) else {
            atomicTableCaretBoundaryLocation = nil
            return proposed
        }

        let boundary: Int
        if point.y < tableRect.minY {
            boundary = table.fullRange.location
        } else if point.y > tableRect.maxY {
            boundary = NSMaxRange(table.fullRange)
        } else {
            boundary = point.x < tableRect.midX
                ? table.fullRange.location
                : NSMaxRange(table.fullRange)
        }
        atomicTableCaretBoundaryLocation = boundary
        return position(from: beginningOfDocument, offset: boundary) ?? proposed
    }

    private func tableBlockRect(for table: MarkdownTable) -> CGRect? {
        layoutManager.ensureLayout(for: textContainer)
        let glyphs = layoutManager.glyphRange(forCharacterRange: table.header.lineRange,
                                              actualCharacterRange: nil)
        guard glyphs.length > 0 else { return nil }
        var headerRect: CGRect?
        layoutManager.enumerateLineFragments(forGlyphRange: glyphs) { lineRect, _, _, _, stop in
            headerRect = lineRect.offsetBy(dx: self.textContainerInset.left,
                                           dy: self.textContainerInset.top)
            stop.pointee = true
        }
        guard let headerRect else { return nil }
        let font = textStorage.attribute(.font,
                                         at: table.header.lineRange.location,
                                         effectiveRange: nil) as? UIFont
            ?? UIFont.preferredFont(forTextStyle: .body)
        let editorWidth = MarkdownTableVisualMetrics.editorWidth(
            viewport: textContainer.size.width - 2 * textContainer.lineFragmentPadding,
            columns: table.columnCount,
            font: font
        )
        let height = MarkdownTableVisualMetrics.blockHeight(
            for: table,
            font: font,
            editorWidth: editorWidth,
            liveMeasurements: (textStorage as? MarkdownStyler)?.tableCellMeasurements[table.fullRange.location] ?? [:]
        )
        let pad = textContainer.lineFragmentPadding
        return CGRect(
            x: textContainerInset.left + pad,
            y: headerRect.maxY - height,
            width: max(0, textContainer.size.width - 2 * pad),
            height: height
        )
    }
}
