import SwiftUI
import UIKit
import UniformTypeIdentifiers

/// Receives `UITextViewDelegate` callbacks and dispatches them to
/// behaviour modules (`ListContinuation`, `IndentHandler`,
/// `BackspaceHandler`, `CursorSnapping`, `CheckboxToggler`,
/// `PasteHandler`, `ToolbarAction`).
///
/// The coordinator itself owns **no business logic** — every actual
/// edit goes through a pure `apply(to: source, selection:)` transform
/// whose tests live alongside the module. The coordinator's job is
/// only:
///   1. Translate a delegate callback into an `EditorIntent`.
///   2. Call `intent.apply(...)`.
///   3. Apply the returned `(text, selection)` back to the text view.
///   4. Sync the binding.
///
/// Modules land progressively under TDD. The coordinator delegates
/// to UIKit's default behaviour when no smart override applies.
final class EditorCoordinator: NSObject,
                               UITextViewDelegate,
                               @MainActor UIEditMenuInteractionDelegate,
                               MarkdownIndentDelegate,
                               MarkdownPasteDelegate,
                               MarkdownArrowDelegate,
                               MarkdownCommandDelegate,
                               UITextDropDelegate,
                               UIGestureRecognizerDelegate {
    private var textBinding: Binding<String>
    private var textSynchronizationGeneration = 0

    /// A representable update can belong to an older SwiftUI render pass than
    /// the latest native keystroke. Read the binding outside that render pass
    /// before replacing text, so a stale echo cannot rewind text or the caret.
    func synchronizeTextBinding(_ binding: Binding<String>, with textView: UITextView) {
        textBinding = binding
        textSynchronizationGeneration &+= 1
        let generation = textSynchronizationGeneration
        guard textView.text != binding.wrappedValue, textView.markedTextRange == nil else { return }
        DispatchQueue.main.async { [weak self, weak textView] in
            guard let self, let textView,
                  self.textSynchronizationGeneration == generation,
                  textView.markedTextRange == nil,
                  let storage = textView.textStorage as? MarkdownStyler else { return }
            let source = self.textBinding.wrappedValue
            guard storage.string != source else { return }
            let diff = TextDiff.minimal(from: storage.string, to: source)
            storage.replaceCharacters(in: diff.range, with: diff.replacement)
            self.refreshTableControls()
        }
    }
    let layoutDelegate = MarkdownLayoutDelegate()
    weak var cursorIndicator: UILabel?
    weak var textViewRef: UITextView?
    #if targetEnvironment(macCatalyst)
    weak var formattingBridge: DocumentFocusBridge?
    #endif
    /// Document-mode hooks, set only by `DocumentBodyEditor` (the non-scrolling
    /// editor embedded in `ItemDocumentView`'s page). Fired after every text
    /// change, caret move, and programmatic edit so the host can keep the caret
    /// visible inside the *enclosing* scroll view — a non-scrolling text view
    /// can't do it itself. Nil in the full-screen editor, where the text view
    /// scrolls natively.
    var onHistoryChanged: (() -> Void)?
    var onEditorInteraction: (() -> Void)?
    var onRequestDocumentLink: ((DocumentLinkEditorSelection) -> Void)?
    var onRequestAttachment: ((DocumentLinkEditorSelection, Data?) -> Void)?
    var onOpenAttachment: ((String) -> Void)?
    var onOpenLink: ((URL) -> Void)?
    var onTableBandSelectionChanged: ((Bool) -> Void)?
    var onCopySelectionChanged: ((Bool) -> Void)?
    weak var formatPanelSession: MarkdownFormatPanelSession?
    private var codeHighlightTask: Task<Void, Never>?
    private var highlightedSource: String?
    private var codeCompletion: MarkdownCodeCompletionController?
    private var refreshingSyntax = false
    private var renderTask: Task<Void, Never>?
    private var renderedOverlayController: MarkdownRenderedOverlayController?
    private var mediaOverlayController: MarkdownMediaOverlayController?
    private var previewOverlay: MarkdownPreviewOverlayController?
    var onPreviewLink: ((MarkdownInlineLink) -> Void)?
    func configurePreviews(_ context: DocumentPreviewContext, in textView: UITextView) {
        guard let storage = textView.textStorage as? MarkdownStyler else { return }
        if previewOverlay == nil && !context.cards.isEmpty {
            previewOverlay = MarkdownPreviewOverlayController(textView: textView)
        }
        previewOverlay?.onAction = context.onAction
        if !context.cards.isEmpty { storage.previewMetrics = PreviewRowMetrics(traits: textView.traitCollection) }
        if storage.previewCards != context.cards {
            storage.previewCards = context.cards
            textView.invalidateIntrinsicContentSize()
            textView.setNeedsLayout()
        }
    }
    private var tableOverlayController: MarkdownTableOverlayController?
    private weak var checkboxTapRecognizer: UIGestureRecognizer?
    private weak var attachmentTapRecognizer: UIGestureRecognizer?
    private weak var linkLongPressRecognizer: UIGestureRecognizer?
    private var linkEditMenuInteraction: UIEditMenuInteraction?
    /// Last width SwiftUI proposed while self-sizing (document mode only) —
    /// reused when a layout pass proposes none, so a transient narrow width
    /// can't wrap the document and lock in a wrong height.
    var lastMeasuredWidth: CGFloat = 0
    private var lastSelectionLocation: Int = 0
    private var isNormalizingTableSelection = false
    /// True while `applyResult` is pushing an edit through the text input
    /// layer. Lets that re-entrant `shouldChangeTextIn` callback pass straight
    /// through instead of re-running a smart transform on already-transformed
    /// text.
    private var isApplyingResult = false

    init(text: Binding<String>) {
        self.textBinding = text
        super.init()
    }

    func registerCheckboxTapRecognizer(_ recognizer: UIGestureRecognizer) {
        checkboxTapRecognizer = recognizer
    }

    func registerAttachmentTapRecognizer(_ recognizer: UIGestureRecognizer) {
        attachmentTapRecognizer = recognizer
    }

    func registerLinkLongPressRecognizer(_ recognizer: UIGestureRecognizer,
                                         editMenuInteraction: UIEditMenuInteraction) {
        linkLongPressRecognizer = recognizer
        linkEditMenuInteraction = editMenuInteraction
    }

    // MARK: shouldChangeTextIn — Return / Backspace / paste interception

    func textView(_ textView: UITextView,
                  shouldChangeTextIn range: NSRange,
                  replacementText text: String) -> Bool {
        // Our own minimal edit (from applyResult) must perform normally, not
        // re-trigger a smart transform on already-transformed text.
        if isApplyingResult || textView.markedTextRange != nil { return true }
        guard let storage = textView.textStorage as? MarkdownStyler,
              storage.mode == .live else { return true }

        let attachmentRange = storage.expandPreviews(MarkdownAttachmentEditing.expandedRange(range, in: storage.string))
        let atomicRange = text.isEmpty
            ? MarkdownTableAtomicEditing.deletionRange(
                attachmentRange,
                caret: textView.selectedRange.location,
                in: storage.string
            )
            : MarkdownTableAtomicEditing.replacementRange(attachmentRange, in: storage.string)
        if atomicRange != range {
            let ns = storage.string as NSString
            let source = ns.replacingCharacters(in: atomicRange, with: text)
            let selection = NSRange(
                location: atomicRange.location + (text as NSString).length,
                length: 0
            )
            applyResult((source, selection), to: textView, storage: storage)
            return false
        }

        // Visible source inside code/math blocks is ordinary text. A YAML
        // dash or a quoted shell command must not behave like a hidden list
        // marker, including while its closing fence has not been typed yet.
        if Self.isLiteralBlock(at: range.location, in: storage) { return true }

        let ns = storage.string as NSString
        let proposedSource = ns.replacingCharacters(in: range, with: text)
        let proposedSelection = NSRange(
            location: range.location + (text as NSString).length,
            length: 0
        )
        let normalized = MarkdownTableBlockSpacing.normalized(
            source: proposedSource,
            selection: proposedSelection
        )
        if normalized.source != proposedSource {
            applyResult(normalized, to: textView, storage: storage)
            return false
        }

        // Smart Return: plain `\n` at caret on a list-marker line.
        if text == "\n", range.length == 0 {
            let ns = storage.string as NSString
            let lineRange = ns.lineRange(for: NSRange(location: range.location, length: 0))
            let raw = ns.substring(with: lineRange)
            let lineContent = raw.hasSuffix("\n") ? String(raw.dropLast()) : raw
            if ListMarker.detect(in: lineContent) != nil {
                let result = EditorIntent.enter.apply(to: storage.string, selection: range)
                applyResult(result, to: textView, storage: storage)
                return false
            }
        }

        // Hardware Tab can arrive from Simulator / external keyboards
        // as literal replacement text instead of the UIKeyCommand path.
        // Keep it semantic: indent the current line rather than
        // inserting a tab character into the Markdown source.
        if text == "\t", range.length == 0 {
            let result = EditorIntent.toolbar(.indent)
                .apply(to: storage.string, selection: range)
            applyResult(result, to: textView, storage: storage)
            return false
        }

        // Smart Backspace: single-char deletion immediately before the
        // caret, current line is a list item, caret at content start.
        if text.isEmpty, range.length == 1,
           range.location + 1 == textView.selectedRange.location {
            let caretBefore = textView.selectedRange.location
            let ns = storage.string as NSString
            let lineRange = ns.lineRange(for: NSRange(location: caretBefore, length: 0))
            let raw = ns.substring(with: lineRange)
            let lineContent = raw.hasSuffix("\n") ? String(raw.dropLast()) : raw
            if let marker = ListMarker.detect(in: lineContent),
               caretBefore == lineRange.location + marker.contentStart {
                let selection = NSRange(location: caretBefore, length: 0)
                let result = EditorIntent.backspace.apply(to: storage.string,
                                                          selection: selection)
                applyResult(result, to: textView, storage: storage)
                return false
            }
        }

        // Block typing into the marker zone — characters inserted between
        // the bullet/checkbox and its content would either corrupt the
        // marker (`- x[ ] todo` no longer parses as a task) or appear at
        // a visually impossible position. Redirect single-caret inserts
        // to the line's content-start instead.
        if !text.isEmpty, range.length == 0 {
            let ns = storage.string as NSString
            let lineRange = ns.lineRange(for: NSRange(location: range.location, length: 0))
            let raw = ns.substring(with: lineRange)
            let lineContent = raw.hasSuffix("\n") ? String(raw.dropLast()) : raw
            if let marker = ListMarker.detect(in: lineContent) {
                let contentStartGlobal = lineRange.location + marker.contentStart
                // Position zero of the marker is a valid document boundary:
                // allow text before it. Only redirect insertions *inside* the
                // marker, where they would corrupt invisible syntax.
                if range.location > lineRange.location,
                   range.location < contentStartGlobal {
                    let inserted = ns.replacingCharacters(
                        in: NSRange(location: contentStartGlobal, length: 0),
                        with: text
                    )
                    let newSelection = NSRange(
                        location: contentStartGlobal + (text as NSString).length,
                        length: 0
                    )
                    applyResult((inserted, newSelection), to: textView, storage: storage)
                    return false
                }
            }
        }

        return true
    }

    // MARK: Binding sync

    func textViewDidBeginEditing(_ textView: UITextView) {
        #if targetEnvironment(macCatalyst)
        formattingBridge?.refreshFormattingContext()
        #endif
        tableOverlayController?.deactivateTableSelections()
        MarkdownProseAssistance.update(textView)
    }

    func tableBandSelectionDidChange(_ isActive: Bool) {
        onTableBandSelectionChanged?(isActive)
    }

    func deactivateTableSelections() {
        tableOverlayController?.deactivateTableSelections()
    }

    func focusTableCell(
        tableLocation: Int,
        address: MarkdownTableCellAddress,
        range: NSRange
    ) {
        tableOverlayController?.focusCell(
            tableLocation: tableLocation,
            address: address,
            range: range
        )
    }

    func textViewDidChange(_ textView: UITextView) {
        textBinding.wrappedValue = textView.text
        onHistoryChanged?()
        guard textView.markedTextRange == nil else { return }
        updateCursorIndicator(textView.selectedRange)
        // Force-invalidate glyphs + layout for the WHOLE document after
        // every text change. Reason: `MarkdownStyler.applyLiveStyling`
        // re-attributes every line on every edit by mutating `backing`
        // directly (bypassing the textStorage edit-notification path).
        // The framework auto-invalidates only the chars UIKit knows
        // changed (the typed char + maybe surrounding line), so sibling
        // list rows whose marker-char font we JUST switched to zero-
        // width keep stale full-width glyphs in the layout manager's
        // cache — shoving those rows one indent unit too far right.
        // Calling `invalidateGlyphs` from `processEditing` crashes Text
        // Kit ("attempted glyph generation while textStorage is
        // editing"); calling it here, after the whole edit chain
        // settles, is the documented-safe place.
        let full = NSRange(location: 0, length: textView.textStorage.length)
        textView.layoutManager.invalidateGlyphs(forCharacterRange: full,
                                                changeInLength: 0,
                                                actualCharacterRange: nil)
        textView.layoutManager.invalidateLayout(forCharacterRange: full,
                                                actualCharacterRange: nil)
        onEditorInteraction?()
        refreshFormatPanelState()
    }

    func textViewDidChangeSelection(_ textView: UITextView) {
        guard !isNormalizingTableSelection, textView.markedTextRange == nil else { return }
        MarkdownProseAssistance.update(textView)
        // Snap the caret out of phantom marker zones in the direction
        // of motion. UIKit-driven left/right/up/down + taps go through
        // here. Selection ranges (length > 0) are left alone — only
        // bare carets get snapped. Tap-style jumps (across a line
        // boundary) always land on the destination line's content
        // start; arrow-style movement (within one line) uses the
        // forward/backward direction so Left arrow from content start
        // jumps to the previous line.
        if textView.selectedRange.length == 0,
           let storage = textView.textStorage as? MarkdownStyler,
           storage.mode == .live,
           !Self.isLiteralBlock(at: textView.selectedRange.location, in: storage) {
            let original = textView.selectedRange.location
            let movingForward = original >= lastSelectionLocation
            let ns = storage.string as NSString
            let prevLine: NSRange = {
                guard ns.length > 0 else { return NSRange(location: 0, length: 0) }
                let probe = min(lastSelectionLocation, max(0, ns.length - 1))
                return ns.lineRange(for: NSRange(location: probe, length: 0))
            }()
            let newLine: NSRange = {
                guard ns.length > 0 else { return NSRange(location: 0, length: 0) }
                let probe = min(original, max(0, ns.length - 1))
                return ns.lineRange(for: NSRange(location: probe, length: 0))
            }()
            let sameLine = (prevLine.location == newLine.location)
            let snapped = CursorSnapping.snapped(original,
                                                 in: storage.string,
                                                 movingForward: movingForward,
                                                 sameLineMovement: sameLine)
            let cellSnapped = MarkdownTableParser.snappedSelection(
                NSRange(location: snapped, length: 0),
                in: storage.string
            ).location
            let attachmentSnapped = MarkdownAttachmentEditing.snappedCaret(cellSnapped, previous: lastSelectionLocation, in: storage.string)
            let tableSnapped = MarkdownTableAtomicEditing.snappedCaret(
                storage.snapPreview(attachmentSnapped, previous: lastSelectionLocation),
                previous: lastSelectionLocation,
                in: storage.string
            )
            if tableSnapped != original {
                isNormalizingTableSelection = true
                textView.selectedRange = NSRange(location: tableSnapped, length: 0)
                isNormalizingTableSelection = false
            }
        } else if textView.selectedRange.length > 0,
                  let storage = textView.textStorage as? MarkdownStyler,
                  storage.mode == .live {
            let expanded = MarkdownTableParser.expandedAtomicSelection(
                storage.expandPreviews(MarkdownAttachmentEditing.expandedRange(textView.selectedRange, in: storage.string)),
                in: storage.string
            )
            if expanded != textView.selectedRange {
                isNormalizingTableSelection = true
                textView.selectedRange = expanded
                isNormalizingTableSelection = false
            }
        }
        lastSelectionLocation = textView.selectedRange.location
        updateCursorIndicator(textView.selectedRange)
        if let storage = textView.textStorage as? MarkdownStyler {
            storage.cursorRange = textView.selectedRange
            syncTypingAttributes(for: textView.selectedRange,
                                 in: textView,
                                 storage: storage)
        }
        onEditorInteraction?()
        refreshFormatPanelState()
        copySelectionDidChange()
        DispatchQueue.main.async { [weak self] in
            self?.tableOverlayController?.clearInactiveBandSelections()
        }
    }

    func textViewDidEndEditing(_ textView: UITextView) {
        guard let storage = textView.textStorage as? MarkdownStyler else { return }
        storage.cursorRange = NSRange(location: NSNotFound, length: 0)
        textView.setNeedsDisplay()
        updateCursorIndicator(storage.cursorRange)
        refreshFormatPanelState()
        copySelectionDidChange()
    }

    // MARK: Checkbox tap gesture

    /// Slop on each side of the rendered SF Symbol image when hit-
    /// testing a checkbox tap. The image itself is ~17pt wide; with
    /// 8pt slop on both sides the effective target is ~33pt — wide
    /// enough for finger taps and pixel-precise mouse clicks, narrow
    /// enough that taps in a row's CONTENT area still fall through to
    /// cursor placement (matters for nested rows where the parent's
    /// content x overlaps the nested row's checkbox x).
    private static let checkboxHitSlop: CGFloat = 8

    /// Resolve the character range of the line containing `touchPoint`
    /// (view coords) using a Y-only line-fragment scan. Avoids
    /// `glyphIndex(for:in:)` because the marker chars `-`, ` `, `[`,
    /// ` `, `]` are all zero-width-fonted and confuse column-aware
    /// glyph lookups. Returns nil if the touch isn't vertically on any
    /// laid-out line.
    private func taskLineRange(for touchPoint: CGPoint,
                               in textView: UITextView,
                               storage: MarkdownStyler) -> (lineRange: NSRange, marker: ListMarker)? {
        let ns = storage.string as NSString
        guard storage.mode == .live, ns.length > 0 else { return nil }
        let layout = textView.layoutManager
        layout.ensureLayout(for: textView.textContainer)
        let insetTop = textView.textContainerInset.top
        let containerY = touchPoint.y - insetTop
        // Force layout for the full glyph range so enumerateLineFragments
        // sees a complete picture (lazy generation otherwise skips
        // unrequested ranges).
        let totalGlyphs = layout.numberOfGlyphs
        guard totalGlyphs > 0 else { return nil }
        var hitGlyphRange: NSRange?
        layout.enumerateLineFragments(forGlyphRange: NSRange(location: 0, length: totalGlyphs)) {
            _, usedRect, _, glyphRange, stop in
            if containerY >= usedRect.minY && containerY < usedRect.maxY {
                hitGlyphRange = glyphRange
                stop.pointee = true
            }
        }
        // Empty space below a checklist belongs to cursor placement. Only
        // the first visual line of a wrapped task actually has a checkbox.
        guard let hitGlyphRange else { return nil }
        let charIndex = layout.characterIndexForGlyph(at: hitGlyphRange.location)
        let lineRange = ns.lineRange(for: NSRange(location: min(charIndex, ns.length - 1), length: 0))
        let raw = ns.substring(with: lineRange)
        let lineContent = raw.hasSuffix("\n") ? String(raw.dropLast()) : raw
        guard let marker = ListMarker.detect(in: lineContent),
              case .task = marker.kind,
              NSLocationInRange(layout.glyphIndexForCharacter(at: lineRange.location), hitGlyphRange),
              storage.attribute(.sfSymbolCheckbox,
                                at: lineRange.location + marker.indent + 2,
                                effectiveRange: nil) is String else { return nil }
        return (lineRange, marker)
    }

    /// Shared by recognizer admission and dispatch so a programmatic gesture
    /// cannot toggle a task outside the checkbox's actual visible bounds.
    func checkboxStateIndex(at point: CGPoint, in textView: UITextView) -> Int? {
        guard let storage = textView.textStorage as? MarkdownStyler,
              let (lineRange, marker) = taskLineRange(for: point, in: textView, storage: storage),
              let symbolName = storage.attribute(.sfSymbolCheckbox,
                                                 at: lineRange.location + marker.indent + 2,
                                                 effectiveRange: nil) as? String,
              let image = UIImage(systemName: symbolName, withConfiguration:
                UIImage.SymbolConfiguration(font: .preferredFont(forTextStyle: .body))) else { return nil }
        let paragraph = storage.attribute(.paragraphStyle,
                                          at: lineRange.location,
                                          effectiveRange: nil) as? NSParagraphStyle
        let imageLeft = textView.textContainerInset.left
            + textView.textContainer.lineFragmentPadding
            + (paragraph?.firstLineHeadIndent ?? 0)
            + MarkdownChecklistMetrics.symbolLeadingOffset
        guard point.x >= imageLeft - Self.checkboxHitSlop,
              point.x < imageLeft + image.size.width + Self.checkboxHitSlop else { return nil }
        return lineRange.location + marker.indent + 3
    }

    @objc func handleCheckboxTap(_ recognizer: UITapGestureRecognizer) {
        guard let textView = recognizer.view as? UITextView,
              let storage = textView.textStorage as? MarkdownStyler else { return }
        let location = recognizer.location(in: textView)
        guard let stateCharIndex = checkboxStateIndex(at: location, in: textView) else { return }
        let intent = EditorIntent.tapCheckbox(at: stateCharIndex)
        let result = intent.apply(to: storage.string, selection: textView.selectedRange)
        if result.source != storage.string {
            applyResult(result, to: textView, storage: storage)
            #if !os(visionOS)
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
            #endif
        }
    }

    @objc func handleAttachmentTap(_ recognizer: UITapGestureRecognizer) {
        guard let path = attachmentPath(at: recognizer.location(in: recognizer.view)) else { return }
        if let textView = textViewRef, textView.isMarkdownEditingActive,
           let position = textView.closestPosition(to: recognizer.location(in: textView)) {
            textView.becomeFirstResponder()
            textView.selectedRange = NSRange(location: textView.offset(from: textView.beginningOfDocument, to: position), length: 0)
            textViewDidChangeSelection(textView)
        } else { onOpenAttachment?(path) }
    }

    @objc func handleLinkLongPress(_ recognizer: UILongPressGestureRecognizer) {
        guard recognizer.state == .began,
              let textView = recognizer.view as? UITextView,
              let link = inlineLink(at: recognizer.location(in: textView), in: textView) else { return }
        textView.becomeFirstResponder()
        textView.selectedRange = link.labelRange
        if let storage = textView.textStorage as? MarkdownStyler {
            storage.cursorRange = link.labelRange
        }
        let configuration = UIEditMenuConfiguration(
            identifier: nil,
            sourcePoint: recognizer.location(in: textView)
        )
        linkEditMenuInteraction?.presentEditMenu(with: configuration)
    }

    /// Exact visible-glyph hit testing keeps dense/wrapped links independent:
    /// a long press in ordinary text on the same line still belongs to UIKit.
    private func inlineLink(at point: CGPoint, in textView: UITextView) -> MarkdownInlineLink? {
        guard let storage = textView.textStorage as? MarkdownStyler,
              storage.mode == .live,
              storage.length > 0 else { return nil }
        let layout = textView.layoutManager
        _ = layout.glyphRange(for: textView.textContainer)

        for link in MarkdownInlineLink.links(in: storage.string) {
            guard link.isActionableProseLink || MarkdownAttachmentIndex.isSafeRelativePath(link.destination) else { continue }
            let labelGlyphs = layout.glyphRange(
                forCharacterRange: link.labelRange,
                actualCharacterRange: nil
            )
            var hit = false
            layout.enumerateLineFragments(forGlyphRange: labelGlyphs) {
                _, _, _, lineGlyphs, stop in
                let intersection = NSIntersectionRange(labelGlyphs, lineGlyphs)
                guard intersection.length > 0 else { return }
                var rect = layout.boundingRect(
                    forGlyphRange: intersection,
                    in: textView.textContainer
                )
                rect.origin.x += textView.textContainerInset.left
                rect.origin.y += textView.textContainerInset.top
                if rect.insetBy(dx: -2, dy: -4).contains(point) {
                    hit = true
                    stop.pointee = true
                }
            }
            if hit { return link }
        }
        return nil
    }

    // MARK: Native text-item actions

    func textView(_ textView: UITextView,
                  primaryActionFor textItem: UITextItem,
                  defaultAction: UIAction) -> UIAction? {
        guard case .link(let url) = textItem.content else { return defaultAction }
        if textView.isMarkdownEditingActive {
            return UIAction { [weak textView] _ in
                guard let textView else { return }
                textView.becomeFirstResponder()
                textView.selectedRange = NSRange(location: textItem.range.location, length: 0)
                textView.delegate?.textViewDidChangeSelection?(textView)
            }
        }
        return primaryActionForMarkdownLink(url, defaultAction: defaultAction)
    }

    func textView(_ textView: UITextView,
                  menuConfigurationFor textItem: UITextItem,
                  defaultMenu: UIMenu) -> UITextItem.MenuConfiguration? {
        // Link long-press is selection + the native edit menu, not a preview
        // or Lists-specific context menu.
        guard case .link = textItem.content else {
            return .init(menu: defaultMenu)
        }
        return nil
    }

    func editMenuInteraction(_ interaction: UIEditMenuInteraction,
                             menuFor configuration: UIEditMenuConfiguration,
                             suggestedActions: [UIMenuElement]) -> UIMenu? {
        guard let textView = textViewRef else { return nil }
        return linkEditingMenu(in: textView, ranges: [textView.selectedRange], suggestedActions: suggestedActions)
    }

    func textView(_ textView: UITextView, editMenuForTextInRanges ranges: [NSValue], suggestedActions: [UIMenuElement]) -> UIMenu? {
        linkEditingMenu(in: textView, ranges: ranges.map(\.rangeValue), suggestedActions: suggestedActions)
    }

    private func linkEditingMenu(in textView: UITextView, ranges: [NSRange], suggestedActions: [UIMenuElement]) -> UIMenu? {
        guard let link = MarkdownInlineLink.links(in: textView.text).first(where: { link in
            (link.isActionableProseLink || MarkdownAttachmentIndex.isSafeRelativePath(link.destination)) && ranges.contains { range in
                range.location >= link.markdownRange.location && NSMaxRange(range) <= NSMaxRange(link.markdownRange)
            }
        }), let url = link.url else { return nil }
        let open = UIAction(title: "Open", image: UIImage(systemName: "arrow.up.right.square"), identifier: UIAction.Identifier("markdown.link.open")) { [weak self] _ in
            if let handler = self?.onOpenLink { handler(url) }
            else { UIApplication.shared.open(url) }
        }
        var actions: [UIMenuElement] = [open]
        if onPreviewLink != nil, link.previewTarget == nil,
           (!link.destination.contains("#") || DocumentListDestination.isListPath(link.destination)),
           DocumentMarkdownIndex.isPotentialInternalDestination(link.destination),
           (textView.textStorage as? MarkdownStyler)?.mode == .live {
            actions.append(UIAction(title: "Show Preview", image: UIImage(systemName: "rectangle.inset.filled"),
                                    identifier: UIAction.Identifier("markdown.link.preview")) { [weak self] _ in
                self?.onPreviewLink?(link)
            })
        }
        return UIMenu(children: actions + suggestedActions)
    }

    func primaryActionForMarkdownLink(
        _ url: URL,
        defaultAction: UIAction
    ) -> UIAction? {
        guard onOpenLink != nil else { return defaultAction }
        return UIAction { [weak self] _ in self?.onOpenLink?(url) }
    }

    func attachmentPath(at point: CGPoint) -> String? {
        guard let textView = textViewRef,
              let storage = textView.textStorage as? MarkdownStyler,
              storage.mode == .live,
              storage.length > 0 else { return nil }
        let layout = textView.layoutManager
        layout.ensureLayout(for: textView.textContainer)
        let y = point.y - textView.textContainerInset.top
        var hitRange: NSRange?
        layout.enumerateLineFragments(
            forGlyphRange: NSRange(location: 0, length: layout.numberOfGlyphs)
        ) { _, used, _, glyphRange, stop in
            if y >= used.minY, y < used.maxY {
                hitRange = layout.characterRange(forGlyphRange: glyphRange, actualGlyphRange: nil)
                stop.pointee = true
            }
        }
        guard let hitRange, hitRange.location < storage.length else { return nil }
        if let path = storage.attribute(.markdownLocalImage, at: hitRange.location, effectiveRange: nil) as? String {
            return path
        }
        var found: String?
        storage.enumerateAttribute(.localAttachmentLink, in: hitRange, options: []) { value, range, stop in
            guard let path = value as? String else { return }
            // Inline file links share lines with prose and with other files.
            // A Y-only match makes every tap open the first link on that
            // line. Hit the visible label glyphs for this line fragment.
            let glyphs = layout.glyphRange(forCharacterRange: range, actualCharacterRange: nil)
            let rect = layout.boundingRect(forGlyphRange: glyphs, in: textView.textContainer)
                .offsetBy(dx: textView.textContainerInset.left, dy: textView.textContainerInset.top)
            guard rect.insetBy(dx: -2, dy: -4).contains(point) else { return }
            found = path
            stop.pointee = true
        }
        return found
    }

    // Filter: the tap recognizer should ONLY consume taps that land in
    // the checkbox area of a task line. The literal `[ ]` chars are
    // zero-width-fonted and overlaid with an SF Symbol image, so the
    // visible checkbox occupies a region the typesetter doesn't know
    // about. We hit-test geometrically:
    //   1. Find the line by Y (resilient to zero-width-marker columns).
    //   2. Only task lines qualify.
    //   3. Tap-X must be in the leftmost `checkboxHitZoneWidth` of the
    //      view — wider than the rendered symbol so mouse-precise
    //      clicks in the simulator catch reliably.
    // Content taps fall through to UITextView's cursor placement with
    // `CursorSnapping` pushing the caret past the marker.
    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer,
                           shouldReceive touch: UITouch) -> Bool {
        guard let textView = textViewRef,
              textView.textStorage is MarkdownStyler else { return false }
        // Hosted media owns its playback controls and attachment context menu.
        var touchedView = touch.view
        while let view = touchedView, view !== textView {
            if view.accessibilityIdentifier?.hasPrefix("markdown.media.overlay.") == true
                || view.accessibilityIdentifier?.hasPrefix("markdown.preview.overlay.") == true { return false }
            touchedView = view.superview
        }
        let location = touch.location(in: textView)

        if gestureRecognizer === attachmentTapRecognizer {
            return attachmentPath(at: location) != nil
        }

        if gestureRecognizer === linkLongPressRecognizer {
            return inlineLink(at: location, in: textView) != nil
        }

        return checkboxStateIndex(at: location, in: textView) != nil
    }

    // MARK: Hardware Tab / Shift-Tab (via MarkdownIndentDelegate)

    func markdownTextView(_ textView: UITextView, didRequestIndent outdent: Bool) {
        handleToolbarAction(outdent ? .outdent : .indent)
    }

    // MARK: Hardware Up / Down (via MarkdownArrowDelegate)

    /// Content-column vertical move. UIKit's default Up/Down picks the
    /// destination position by absolute x — which fails for task / list
    /// lines whose marker chars are all collapsed to a 0.01pt font and
    /// therefore share the same x. `CursorSnapping.move` tracks the
    /// column RELATIVE to content-start instead, so "to|do" + Down
    /// lands at "an|other todo" (column 2 of content), not at the
    /// content start of the next row.
    func markdownTextView(_ textView: UITextView, didRequestVerticalMove direction: MoveDirection) {
        guard let storage = textView.textStorage as? MarkdownStyler else { return }
        let result = CursorSnapping.move(direction: direction,
                                         modifiers: [],
                                         in: storage.string,
                                         selection: textView.selectedRange)
        guard result.selection != textView.selectedRange else { return }
        textView.selectedRange = result.selection
        storage.cursorRange = result.selection
        syncTypingAttributes(for: result.selection, in: textView, storage: storage)
        refreshFormatPanelState()
    }

    // MARK: Paste interception (via MarkdownPasteDelegate)

    var pasteboard: UIPasteboard?

    func markdownTextViewDidRequestPaste(_ textView: UITextView) -> Bool {
        guard textView.textStorage is MarkdownStyler else { return false }
        let pasteboard = self.pasteboard ?? .general

        // URL: wrap selected text as a Markdown link. Without a selection the
        // URL remains ordinary source text (and is still linkable in Live
        // Markdown through the editor's bare-URL presentation).
        if let url = pasteboard.url {
            return applyPastePayload(.url(url), to: textView)
        }

        // Plain string (the common path)
        if let string = pasteboard.string {
            return applyPastePayload(.text(string), to: textView)
        }

        if let image = pasteboard.image,
           let data = image.jpegData(compressionQuality: 0.92) ?? image.pngData(),
           let selection = currentSelectionForDocumentLink(),
           let onRequestAttachment {
            onRequestAttachment(
                DocumentLinkEditorSelection(
                    range: selection.selection,
                    selectedText: selection.selectedText
                ),
                data
            )
            return true
        }
        return false
    }

    /// Pure-payload entry point shared with focused tests. Keeping the entire
    /// transform in one `replace` call makes URL and table paste one native
    /// undo operation.
    @discardableResult
    func applyPastePayload(_ payload: PasteHandler.Payload,
                           to textView: UITextView) -> Bool {
        guard let storage = textView.textStorage as? MarkdownStyler else { return false }
        let result = PasteHandler.apply(
            payload,
            to: storage.string,
            selection: textView.selectedRange,
            allowsStructuredPaste: storage.mode == .live
                && !Self.isLiteralBlock(at: textView.selectedRange.location, in: storage)
        )
        applyResult(result, to: textView, storage: storage)
        return true
    }

    func textDroppableView(
        _ textDroppableView: UIView & UITextDroppable,
        proposalForDrop drop: any UITextDropRequest
    ) -> UITextDropProposal {
        guard drop.dropSession.items.contains(where: {
            $0.itemProvider.hasItemConformingToTypeIdentifier(UTType.image.identifier)
        }), onRequestAttachment != nil else {
            return drop.suggestedProposal
        }
        let proposal = UITextDropProposal(operation: .copy)
        proposal.dropPerformer = .delegate
        proposal.dropAction = .insert
        return proposal
    }

    func textDroppableView(
        _ textDroppableView: UIView & UITextDroppable,
        willPerformDrop drop: any UITextDropRequest
    ) {
        guard let textView = textDroppableView as? UITextView,
              let dragItem = drop.dropSession.items.first(where: {
                  $0.itemProvider.hasItemConformingToTypeIdentifier(UTType.image.identifier)
              }) else { return }
        let location = textView.offset(from: textView.beginningOfDocument, to: drop.dropPosition)
        let selection = DocumentLinkEditorSelection(
            range: NSRange(location: location, length: 0),
            selectedText: ""
        )
        dragItem.itemProvider.loadDataRepresentation(forTypeIdentifier: UTType.image.identifier) {
            [weak self] data, _ in
            guard let data else { return }
            DispatchQueue.main.async {
                self?.onRequestAttachment?(selection, data)
            }
        }
    }

    // MARK: Accessory toolbar actions

    /// Dispatch a single toolbar action through the `EditorIntent.toolbar`
    /// path. The accessory bar (`MarkdownReminderToolbar`) calls this
    /// for every button tap.
    func handleToolbarAction(_ action: ToolbarAction) {
        if tableOverlayController?.hasActiveCellEditor == true {
            _ = tableOverlayController?.performToolbarActionInActiveCell(action)
            refreshFormatPanelState()
            return
        }
        guard let textView = textViewRef,
              let storage = textView.textStorage as? MarkdownStyler else { return }
        let intent: EditorIntent = .toolbar(action)
        let result = intent.apply(to: storage.string, selection: textView.selectedRange)
        applyResult(result, to: textView, storage: storage)
        if action == .table { focusFirstCellOfInsertedTable(near: result.selection.location) }
    }

    /// A freshly inserted table opens its first header cell for typing,
    /// with the placeholder selected so the first keystroke replaces it.
    /// Leaving the source selection in place would let the atomic-table
    /// rule widen it to the whole table, and typing would delete it.
    private func focusFirstCellOfInsertedTable(near location: Int) {
        guard let source = textViewRef?.textStorage.string,
              let table = MarkdownTableParser.tables(in: source).first(where: {
                  NSLocationInRange(location, $0.fullRange)
              }),
              let firstCell = table.header.cells.first else { return }
        let address = MarkdownTableCellAddress(row: 0, column: 0)
        let range = NSRange(location: 0, length: (firstCell.text as NSString).length)
        // Wait one runloop turn so the overlay has laid out the new table.
        DispatchQueue.main.async { [weak self] in
            self?.textViewRef?.layoutIfNeeded()
            self?.focusTableCell(
                tableLocation: table.fullRange.location,
                address: address,
                range: range
            )
        }
    }

    func activeFormattingTextView() -> UITextView? {
        tableOverlayController?.activeCellTextView() ?? textViewRef
    }

    func tableCellFormattingDidChange() {
        refreshFormatPanelState()
        onHistoryChanged?()
    }

    /// Legacy hooks retained for the bare indent / outdent / dismiss
    /// surface used by the prior minimal accessory toolbar and (still)
    /// by hardware key commands.
    func handleToolbarIndent() { handleToolbarAction(.indent) }
    func handleToolbarOutdent() { handleToolbarAction(.outdent) }
    func handleToolbarDismiss() {
        if let storage = textViewRef?.textStorage as? MarkdownStyler {
            storage.cursorRange = NSRange(location: NSNotFound, length: 0)
        }
        tableOverlayController?.deactivateTableSelections()
        textViewRef?.endEditing(true)
        textViewRef?.resignFirstResponder()
    }

    func markdownTextViewDidRequestLink(_ textView: UITextView) {
        requestDocumentLink()
    }

    func markdownTextViewDidRequestTable(_ textView: UITextView) {
        handleToolbarAction(.table)
    }

    /// Undo / redo drive the text view's own `UndoManager`, the same one ⌘Z /
    /// the shake gesture use, so toolbar undo and system undo stay in step.
    func handleToolbarUndo() { textViewRef?.undoManager?.undo(); onHistoryChanged?() }
    func handleToolbarRedo() { textViewRef?.undoManager?.redo(); onHistoryChanged?() }

    func installTableControls(in textView: UITextView) {
        if codeCompletion == nil, let editor = textView as? MarkdownInternalTextView {
            let controller = MarkdownCodeCompletionController(textView: editor)
            codeCompletion = controller
            editor.codeCompletion = controller
            controller.insert = { [weak self, weak editor] range, language in
                guard let self, let editor, let storage = editor.textStorage as? MarkdownStyler,
                      NSMaxRange(range) <= storage.length else { return }
                let source = (storage.string as NSString).replacingCharacters(in: range, with: language)
                self.applyResult((source, NSRange(location: range.location + language.utf16.count, length: 0)), to: editor, storage: storage)
            }
        }
        if renderTask == nil {
            renderTask = Task { @MainActor [weak self] in
                for await _ in NotificationCenter.default.notifications(named: MarkdownSyntaxRenderer.didRender) {
                    guard let self, let textView = self.textViewRef else { return }
                    guard textView.markedTextRange == nil else { continue }
                    self.refreshSyntaxRendering()
                    textView.invalidateIntrinsicContentSize()
                    textView.setNeedsLayout()
                    self.refreshTableControls()
                }
            }
        }
        if mediaOverlayController == nil {
            renderedOverlayController = MarkdownRenderedOverlayController(textView: textView)
            mediaOverlayController = MarkdownMediaOverlayController(textView: textView)
        }

        if let markdownTextView = textView as? MarkdownInternalTextView {
            if let storage = markdownTextView.textStorage as? MarkdownStyler,
               storage.mode == .live {
                let normalized = MarkdownTableBlockSpacing.normalized(
                    source: storage.string,
                    selection: markdownTextView.selectedRange
                )
                if normalized.source != storage.string {
                    applyResult(normalized, to: markdownTextView, storage: storage)
                }
            }
            if tableOverlayController?.isAttached(to: markdownTextView) == true {
                tableOverlayController?.refresh()
                return
            }
            tableOverlayController?.detach()
            MarkdownTableOverlayController.removeStaleOverlays(from: markdownTextView)
            tableOverlayController = MarkdownTableOverlayController(
                textView: markdownTextView,
                coordinator: self
            )
            tableOverlayController?.refresh()
        }
    }

    // A cell edits the host's text storage directly. UIKit invalidates
    // document history for an unregistered character change. Give each
    // uninterrupted typing run a private undo target so each edit can
    // replace its own registration without touching any earlier command.
    private final class TableTypingStart {
        let original: String
        init(_ original: String) { self.original = original }
    }

    private struct TableTypingRun {
        weak var field: UITextView?
        let start: TableTypingStart
        let result: String
        let nextLocation: Int
        let time: ContinuousClock.Instant
    }

    private var tableTypingRun: TableTypingRun?

    func endTableTyping() { tableTypingRun = nil }

    private func registerTableTyping(
        _ diff: (range: NSRange, replacement: String), field: UITextView?,
        before: String, after: String, history: UndoManager?
    ) -> Bool {
        guard let field, field.isFirstResponder, field.markedTextRange == nil,
              diff.range.length == 0, diff.replacement.count == 1,
              !diff.replacement.contains(where: \.isNewline),
              let history, history.isUndoRegistrationEnabled, !history.isUndoing, !history.isRedoing else {
            endTableTyping()
            return false
        }
        let now = ContinuousClock.now
        let start: TableTypingStart
        if let last = tableTypingRun, last.field === field, last.nextLocation == diff.range.location,
           now - last.time < .milliseconds(1500), history.canUndo,
           last.result.utf8.elementsEqual(before.utf8) {
            history.removeAllActions(withTarget: last.start)
            start = last.start
        } else {
            start = TableTypingStart(before)
        }
        tableTypingRun = TableTypingRun(field: field, start: start, result: after,
            nextLocation: diff.range.location + diff.replacement.utf16.count, time: now)
        // UndoManager holds its target unowned. Retain only the original
        // source, independent of the editor, until the registration expires.
        history.registerUndo(withTarget: start) { [weak self, start] _ in
            self?.restoreTableEdit(start.original, focus: nil)
        }
        return true
    }

    func applyExternalTableEdit(_ result: (source: String, selection: NSRange),
                                keepFirstResponder responder: UIResponder?,
                                commandOrigin: DocumentEditorFocusTarget? = nil) {
        guard let textView = textViewRef,
              let storage = textView.textStorage as? MarkdownStyler else { return }
        // Table edits are written straight into the Markdown storage, never
        // through the host text view's replace(_:withText:). That UITextInput
        // path hands UIKit's selection controller to the hidden table source
        // (body cells lose their caret) and lets the text-input system rewrite
        // the inserted text: a new divider cell's `---` came back as an em
        // dash, so the table stopped parsing, its overlay was torn down and
        // rebuilt a moment later, and the cell meant to take focus was gone.
        let previous = storage.string
        let diff = TextDiff.minimal(from: previous, to: result.source)
        let isTyping = responder is UITextView
        if diff.range.length != 0 || !diff.replacement.isEmpty {
            let history = textView.undoManager
            if !registerTableTyping(diff, field: responder as? UITextView, before: previous,
                                    after: result.source, history: history) {
                let focus = isTyping ? nil : commandOrigin ?? tableOverlayController?.activeCellLinkSelection()?.focusTarget
                history?.registerUndo(withTarget: self) { coordinator in
                    coordinator.restoreTableEdit(previous, focus: focus)
                }
            }
            history?.setActionName("Edit Table")
            storage.replaceCharacters(in: diff.range, with: diff.replacement)
        }
        let full = NSRange(location: 0, length: storage.length)
        textView.layoutManager.invalidateGlyphs(
            forCharacterRange: full,
            changeInLength: 0,
            actualCharacterRange: nil
        )
        textView.layoutManager.invalidateLayout(
            forCharacterRange: full,
            actualCharacterRange: nil
        )
        textView.setNeedsDisplay()
        textBinding.wrappedValue = result.source
        if isTyping {
            // The field already owns the input transaction. Do not call
            // becomeFirstResponder or rewrite selectedRange here: doing that
            // from textViewDidChange interrupts UIKit before it positions the
            // caret for the inserted character.
            storage.cursorRange = NSRange(location: NSNotFound, length: 0)
            updateCursorIndicator(storage.cursorRange)
        } else if MarkdownTableParser.table(containing: result.selection, in: result.source) == nil {
            // The table itself was removed: leave the caret where it stood.
            let selection = MarkdownSyntax.clamped(result.selection, length: storage.length)
            textView.selectedRange = selection
            storage.cursorRange = selection
            updateCursorIndicator(selection)
        } else {
            // A row or column command: the overlay focuses the target cell.
            storage.cursorRange = NSRange(location: NSNotFound, length: 0)
            updateCursorIndicator(storage.cursorRange)
        }
        onEditorInteraction?()
        refreshFormatPanelState()
        if !isTyping {
            responder?.becomeFirstResponder()
            tableOverlayController?.refresh()
        }
        onHistoryChanged?()
    }

    private func restoreTableEdit(_ source: String, focus: DocumentEditorFocusTarget?) {
        endTableTyping()
        guard let textView = textViewRef else { return }
        let scrollView = (textView as? MarkdownInternalTextView)?.enclosingDocumentScrollView ?? textView
        let scrollOffset = scrollView.contentOffset
        let previous = textView.textStorage.string
        let inverse = focus == nil ? nil : tableOverlayController?.activeCellLinkSelection()?.focusTarget
        textView.undoManager?.registerUndo(withTarget: self) { coordinator in
            coordinator.restoreTableEdit(previous, focus: inverse)
        }
        // Keep the active cell as the input owner while synchronizing the
        // restored source, avoiding a jump to the host's previous selection.
        let activeCell = tableOverlayController?.activeCellTextView()
        if activeCell?.undoManager !== textView.undoManager { activeCell?.undoManager?.removeAllActions() }
        let diff = TextDiff.minimal(from: previous, to: source)
        textView.textStorage.replaceCharacters(in: diff.range, with: diff.replacement)
        textBinding.wrappedValue = source
        tableOverlayController?.synchronizeActiveCellAfterHistory(in: source)
        refreshTableControls()
        // Inserting a column can focus an address that doesn't exist after
        // Undo. Restore the pre-command cell and range, without opening the
        // keyboard for a command performed while reading.
        if activeCell != nil, case let .tableCell(location, address, range) = focus {
            focusTableCell(tableLocation: location, address: address, range: range)
        }
        scrollView.setContentOffset(scrollOffset, animated: false)
        DispatchQueue.main.async { [weak scrollView] in scrollView?.setContentOffset(scrollOffset, animated: false) }
        textView.setNeedsDisplay()
        onHistoryChanged?()
        refreshFormatPanelState()
    }

    func selectTableCell(_ address: MarkdownTableCellAddress, in table: MarkdownTable) {
        guard let textView = textViewRef,
              let storage = textView.textStorage as? MarkdownStyler else { return }
        // The cell editor exclusively owns caret and selection while active.
        // Never move the host UITextView into hidden Markdown source: doing so
        // creates native selection geometry at invisible pipe-table offsets.
        storage.cursorRange = NSRange(location: NSNotFound, length: 0)
        updateCursorIndicator(storage.cursorRange)
        formatPanelSession?.refreshFormatState()
        onEditorInteraction?()
    }

    func requestDocumentLink() {
        guard let onRequestDocumentLink,
              let selection = currentDocumentLinkSelection() else {
            handleToolbarAction(.link)
            return
        }
        onRequestDocumentLink(selection)
    }

    func requestAttachment() {
        guard let onRequestAttachment,
              let selection = currentSelectionForDocumentLink() else {
            handleToolbarAction(.image)
            return
        }
        onRequestAttachment(
            DocumentLinkEditorSelection(
                range: selection.selection,
                selectedText: selection.selectedText
            ),
            nil
        )
    }

    func currentSelectionForDocumentLink() -> (selection: NSRange, selectedText: String)? {
        guard let textView = textViewRef,
              let storage = textView.textStorage as? MarkdownStyler else { return nil }
        let selection = textView.selectedRange
        let ns = storage.string as NSString
        guard selection.location != NSNotFound,
              NSMaxRange(selection) <= ns.length else {
            return nil
        }
        let selected = selection.length > 0 ? ns.substring(with: selection) : ""
        return (selection, selected)
    }

    func currentCopySelection() -> String? {
        if let cellSelection = tableOverlayController?.activeCellLinkSelection(),
           cellSelection.range.length > 0 {
            return cellSelection.selectedText
        }
        guard let textView = textViewRef,
              textView.isFirstResponder,
              let storage = textView.textStorage as? MarkdownStyler else {
            return nil
        }
        return MarkdownCopyExporter.selectedSource(
            in: storage.string,
            range: textView.selectedRange
        )
    }

    func copySelectionDidChange() {
        #if targetEnvironment(macCatalyst)
        formattingBridge?.refreshFormattingContext()
        #endif
        onCopySelectionChanged?(currentCopySelection() != nil)
    }

    func currentEditingPosition() -> DocumentEditorFocusTarget? {
        if let cell = tableOverlayController?.activeCellLinkSelection() { return cell.focusTarget }
        guard let editor = textViewRef, editor.isFirstResponder else { return nil }
        return .body(editor.selectedRange)
    }

    private func currentDocumentLinkSelection() -> DocumentLinkEditorSelection? {
        if let cellSelection = tableOverlayController?.activeCellLinkSelection() {
            return cellSelection
        }
        guard let selection = currentSelectionForDocumentLink() else { return nil }
        return DocumentLinkEditorSelection(
            range: selection.selection,
            selectedText: selection.selectedText
        )
    }

    func replaceDocument(_ source: String) {
        guard let textView = textViewRef, textView.markedTextRange == nil else { return }
        let selection = NSRange(location: min(textView.selectedRange.location, (source as NSString).length), length: 0)
        applyResult((source, selection), to: textView, storage: textView.textStorage)
        onHistoryChanged?()
    }

    // MARK: Apply a (source, selection) result back to the text view

    private func applyResult(_ result: (source: String, selection: NSRange),
                             to textView: UITextView,
                             storage: NSTextStorage) {
        // Apply the transform as the minimal changed range through the
        // UITextInput surface, so UIKit's tracking + the system UndoManager stay
        // consistent (⌘Z / shake undo a sensible chunk instead of the whole doc).
        let diff = TextDiff.minimal(from: storage.string, to: result.source)
        if let start = textView.position(from: textView.beginningOfDocument, offset: diff.range.location),
           let end = textView.position(from: start, offset: diff.range.length),
           let textRange = textView.textRange(from: start, to: end) {
            isApplyingResult = true
            textView.replace(textRange, withText: diff.replacement)
            isApplyingResult = false
        } else {
            // Fallback only if range mapping fails (should not happen).
            let full = NSRange(location: 0, length: storage.length)
            storage.replaceCharacters(in: full, with: result.source)
        }
        textView.selectedRange = result.selection
        if let storage = storage as? MarkdownStyler {
            storage.cursorRange = result.selection
            syncTypingAttributes(for: result.selection,
                                 in: textView,
                                 storage: storage)
        }
        let updatedFull = NSRange(location: 0, length: storage.length)
        textView.layoutManager.invalidateGlyphs(forCharacterRange: updatedFull,
                                                changeInLength: 0,
                                                actualCharacterRange: nil)
        textView.layoutManager.invalidateLayout(forCharacterRange: updatedFull,
                                                actualCharacterRange: nil)
        textView.setNeedsDisplay()
        textBinding.wrappedValue = result.source
        updateCursorIndicator(result.selection)
        onEditorInteraction?()
        refreshFormatPanelState()
    }

    static func isLiteralBlock(at location: Int, in storage: MarkdownStyler) -> Bool {
        guard storage.length > 0, location >= 0, location <= storage.length else { return false }
        // The final newline belongs to the closed fence's styling range,
        // but the empty paragraph after it is ordinary prose. An unfinished
        // fence still owns its EOF caret, even when it ends in a newline.
        if location == storage.length,
           (storage.string as NSString).character(at: location - 1) == 0x0A,
           let fence = MarkdownFenceSyntax.blocks(in: storage.string).last,
           fence.isClosed,
           NSMaxRange(fence.fullRange) == location {
            return false
        }
        let probe = min(location, storage.length - 1)
        return storage.attribute(.codeBlockBody, at: probe, effectiveRange: nil) != nil
    }

    private func syncTypingAttributes(for selection: NSRange,
                                      in textView: UITextView,
                                      storage: NSTextStorage) {
        guard selection.length == 0, storage.length > 0 else {
            resetTypingAttributes(in: textView)
            return
        }
        let ns = storage.string as NSString
        if selection.location == 0 ||
            MarkdownTypingStyle.isEmptyParagraph(in: ns, at: selection.location) {
            resetTypingAttributes(in: textView)
            return
        }
        let probeLocation = min(selection.location, storage.length - 1)
        let paragraph = ns.paragraphRange(for: NSRange(location: probeLocation, length: 0))
        guard paragraph.length > 0 else { return }
        let attributeLocation: Int
        if selection.location < NSMaxRange(paragraph),
           selection.location < storage.length,
           ns.character(at: selection.location) != 0x0A {
            attributeLocation = selection.location
        } else {
            attributeLocation = min(max(selection.location - 1, paragraph.location),
                                    NSMaxRange(paragraph) - 1)
        }
        textView.typingAttributes = sanitizedTypingAttributes(
            storage.attributes(at: attributeLocation, effectiveRange: nil)
        )
    }

    private func sanitizedTypingAttributes(_ attributes: [NSAttributedString.Key: Any])
        -> [NSAttributedString.Key: Any] {
        var sanitized = attributes
        // List markers use kern/SF-Symbol/layout attributes as display
        // scaffolding. If the caret sits just after a marker, UIKit can
        // inherit those onto the active insertion style and visually
        // shove the current row out of alignment.
        sanitized.removeValue(forKey: .kern)
        sanitized.removeValue(forKey: .sfSymbolCheckbox)
        sanitized.removeValue(forKey: .horizontalRule)
        sanitized.removeValue(forKey: .codeBlockBody)
        sanitized.removeValue(forKey: .inlineCodeSpan)
        sanitized.removeValue(forKey: .markdownTableRow)
        sanitized.removeValue(forKey: .renderedSyntaxImage)
        sanitized.removeValue(forKey: .markdownMediaBlock)
        sanitized.removeValue(forKey: .markdownLocalImage)
        if let font = sanitized[.font] as? UIFont, font.pointSize < 1 {
            sanitized[.font] = UIFont.preferredFont(forTextStyle: .body)
            sanitized[.foregroundColor] = UIColor.label
        }
        return sanitized
    }

    private func resetTypingAttributes(in textView: UITextView) {
        let paragraph = NSMutableParagraphStyle()
        paragraph.lineHeightMultiple = 1.2
        textView.typingAttributes = [
            .font: UIFont.preferredFont(forTextStyle: .body),
            .foregroundColor: UIColor.label,
            .paragraphStyle: paragraph
        ]
    }

    private func updateCursorIndicator(_ range: NSRange) {
        cursorIndicator?.accessibilityValue = "\(range.location)-\(range.length)"
    }

    private func refreshFormatPanelState() {
        formatPanelSession?.refreshFormatState()
        refreshTableControls()
    }

    private let syntaxRenderID = UUID().uuidString

    private func refreshSyntaxRendering() {
        guard !refreshingSyntax, let view = textViewRef, view.markedTextRange == nil,
              let storage = view.textStorage as? MarkdownStyler, storage.mode == .live else { return }
        let width = view.bounds.width - view.textContainerInset.left - view.textContainerInset.right - 8
        guard width > 1 else { return }
        refreshingSyntax = true
        defer { refreshingSyntax = false }
        var images: [String: MarkdownRenderedImage] = [:]
        var failures: Set<String> = []
        var diagnostics: [String: String] = [:]
        let spans = MarkdownRenderedSource.spans(in: storage.string)
        if spans.isEmpty {
            if !storage.syntaxImages.isEmpty || !storage.syntaxDiagnostics.isEmpty { storage.syntaxImages = [:]; storage.syntaxFailures = []; storage.syntaxDiagnostics = [:]; storage.invalidateLayoutDependentStyling() }
            return
        }
        let renderer = MarkdownSyntaxRenderer.shared
        for span in spans {
            let key = span.kind + span.source
            switch renderer.state(span, width: width, fontSize: UIFont.preferredFont(forTextStyle: .body).pointSize, dark: view.traitCollection.userInterfaceStyle == .dark, coalescingID: "\(syntaxRenderID):\(span.kind):\(span.range.location)") {
            case .success(let image): images[key] = image
            case .diagnostic(let message): failures.insert(key); diagnostics[key] = message
            case .pending: break
            }
        }
        if images.count != storage.syntaxImages.count || images.contains(where: { storage.syntaxImages[$0.key] !== $0.value }) || failures != storage.syntaxFailures || diagnostics != storage.syntaxDiagnostics {
            storage.syntaxImages = images; storage.syntaxFailures = failures; storage.syntaxDiagnostics = diagnostics
            storage.invalidateLayoutDependentStyling()
            view.invalidateIntrinsicContentSize()
        }
    }

    private func refreshCodeHighlighting() {
        guard let view = textViewRef, let storage = view.textStorage as? MarkdownStyler, view.markedTextRange == nil else { return }
        let source = storage.string
        guard highlightedSource != source else { return }
        highlightedSource = source
        codeHighlightTask?.cancel()
        codeHighlightTask = Task { @MainActor [weak self, weak view, weak storage] in
            do { try await Task.sleep(for: .milliseconds(120)) } catch { return }
            let ns = source as NSString
            var tokens: [String: [MarkdownCodeToken]] = [:]
            for block in MarkdownFenceSyntax.blocks(in: source) {
                guard !Task.isCancelled else { return }
                let language = block.info.split(whereSeparator: \.isWhitespace).first.map(String.init) ?? ""
                guard !language.isEmpty else { continue }
                let body = ns.substring(with: block.contentRange)
                tokens[MarkdownCodeHighlighter.key(language: language, source: body)] = await MarkdownCodeHighlighter.shared.tokens(source: body, language: language)
            }
            guard !Task.isCancelled, let self, let view, let storage, storage.string == source else { return }
            if storage.codeTokens != tokens {
                storage.codeTokens = tokens
                storage.invalidateLayoutDependentStyling()
                view.setNeedsDisplay()
                self.refreshTableControls()
            }
        }
    }

    func refreshTableControls() {
        refreshCodeHighlighting()
        refreshSyntaxRendering()
        tableOverlayController?.refresh()
        mediaOverlayController?.refresh()
        previewOverlay?.refresh()
        renderedOverlayController?.refresh()
        codeCompletion?.refresh()
    }
}
