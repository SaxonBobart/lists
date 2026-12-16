import SwiftUI
import UIKit

/// External text stays literal. A path or URL in a third-party Markdown
/// file must not initiate an attachment lookup, a preview or a request.
struct MarkdownSourceTextView: UIViewRepresentable {
    @Binding var text: String
    let focus: Focus
    var readOnly = false
    var identifier = "markdown.source.text"
    var label = String(localized: "Markdown source")
    var insets = UIEdgeInsets(top: 16, left: 15, bottom: 32, right: 15)

    @MainActor final class Focus {
        weak var view: UITextView?
        private weak var indicator: UIView?
        func find() {
            guard let view, view.window != nil else { return }
            view.becomeFirstResponder()
            view.findInteraction?.presentFindNavigator(showingReplace: false)
        }
        func reveal(_ range: NSRange) async {
            await Task.yield()
            guard !Task.isCancelled, let view, range.location >= 0,
                  range.location <= view.textStorage.length,
                  range.length >= 0, range.length <= view.textStorage.length - range.location else { return }
            view.layoutIfNeeded()
            // Leave the insertion point at the start. The next keystroke
            // shouldn't replace the heading the reader just jumped to.
            view.selectedRange = NSRange(location: range.location, length: 0)
            guard let start = view.selectedTextRange?.start, view.bounds.height > 0 else {
                view.scrollRangeToVisible(range)
                return
            }
            // Show the section below the heading, even when a jump down
            // would otherwise put the heading on the last visible line.
            let caret = view.caretRect(for: start)
            guard caret.minY.isFinite, caret.height > 0 else { view.scrollRangeToVisible(range); return }
            let insets = view.adjustedContentInset
            let limit = view.contentSize.height - view.bounds.height + insets.bottom
            let top = caret.minY - insets.top - view.textContainerInset.top
            let y = max(-insets.top, min(limit, top))
            view.setContentOffset(CGPoint(x: view.contentOffset.x, y: y), animated: false)
            indicateHeading(in: view, at: start, range: range)
        }

        /// Draw on top of the first line instead of changing attributed text
        /// or the selection. Even a short, stationary page shows the result.
        private func indicateHeading(in view: UITextView, at start: UITextPosition, range: NSRange) {
            clearIndicator()
            let source = view.textStorage.string as NSString
            var end = range.location
            source.getLineStart(nil, end: nil, contentsEnd: &end, for: NSRange(location: range.location, length: 0))
            guard end > range.location,
                  let finish = view.position(from: start, offset: end - range.location),
                  let target = view.textRange(from: start, to: finish) else { return }
            let rect = view.firstRect(for: target).insetBy(dx: -4, dy: -1)
            guard !rect.isNull, !rect.isInfinite, !rect.isEmpty else { return }
            let marker = UIView(frame: rect)
            marker.accessibilityIdentifier = "markdown.heading.indicator"
            marker.isUserInteractionEnabled = false
            marker.backgroundColor = .systemYellow.withAlphaComponent(0.25)
            marker.layer.cornerRadius = 4
            view.addSubview(marker)
            indicator = marker
            if UIAccessibility.isVoiceOverRunning {
                let line = source.substring(with: NSRange(location: range.location, length: end - range.location))
                let title = String(line.trimmingCharacters(in: CharacterSet(charactersIn: "#> \t")).prefix(160))
                if !title.isEmpty { UIAccessibility.post(notification: .announcement, argument: title) }
            }
            Task { @MainActor [weak marker] in
                try? await Task.sleep(for: .milliseconds(1_500))
                guard let marker, marker.superview != nil else { return }
                if UIAccessibility.isReduceMotionEnabled { marker.removeFromSuperview(); return }
                UIView.animate(withDuration: 0.25) { marker.alpha = 0 } completion: { _ in marker.removeFromSuperview() }
            }
        }

        func clearIndicator() {
            indicator?.removeFromSuperview()
            indicator = nil
        }

        func finishComposition() {
            if let view, view.markedTextRange != nil { view.unmarkText() }
        }
    }

    final class Coordinator: NSObject, UITextViewDelegate {
        var text: Binding<String>
        weak var focus: Focus?
        init(_ text: Binding<String>) { self.text = text }
        func textViewDidChange(_ textView: UITextView) {
            focus?.clearIndicator()
            text.wrappedValue = textView.text
        }
    }

    func makeCoordinator() -> Coordinator { Coordinator($text) }

    func makeUIView(context: Context) -> UITextView {
        let view = UITextView()
        view.backgroundColor = .clear
        view.textColor = .label
        view.textContainerInset = insets
        view.autocapitalizationType = .none
        view.autocorrectionType = .no
        view.spellCheckingType = .no
        view.smartDashesType = .no
        view.smartQuotesType = .no
        view.smartInsertDeleteType = .no
        view.isFindInteractionEnabled = true
        view.alwaysBounceVertical = true
        #if !os(visionOS)
        view.keyboardDismissMode = .interactive
        #endif
        view.font = UIFontMetrics(forTextStyle: .body).scaledFont(
            for: .monospacedSystemFont(ofSize: 15, weight: .regular))
        view.adjustsFontForContentSizeCategory = true
        view.accessibilityIdentifier = identifier
        view.accessibilityLabel = label
        view.isEditable = !readOnly
        view.text = text
        context.coordinator.focus = focus
        view.delegate = context.coordinator
        focus.view = view
        return view
    }

    func updateUIView(_ view: UITextView, context: Context) {
        context.coordinator.text = $text
        context.coordinator.focus = focus
        focus.view = view
        if view.isEditable != !readOnly { view.isEditable = !readOnly }
        guard view.markedTextRange == nil, !view.text.utf8.elementsEqual(text.utf8) else { return }
        focus.clearIndicator()
        let caret = min(view.selectedRange.location, text.utf16.count)
        view.text = text
        view.selectedRange = NSRange(location: caret, length: 0)
    }
}
