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
        func find() {
            guard let view else { return }
            view.becomeFirstResponder()
            view.findInteraction?.presentFindNavigator(showingReplace: false)
        }
        func finishComposition() {
            if let view, view.markedTextRange != nil { view.unmarkText() }
        }
    }

    final class Coordinator: NSObject, UITextViewDelegate {
        var text: Binding<String>
        init(_ text: Binding<String>) { self.text = text }
        func textViewDidChange(_ textView: UITextView) { text.wrappedValue = textView.text }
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
        view.delegate = context.coordinator
        focus.view = view
        return view
    }

    func updateUIView(_ view: UITextView, context: Context) {
        context.coordinator.text = $text
        focus.view = view
        if view.isEditable != !readOnly { view.isEditable = !readOnly }
        guard view.markedTextRange == nil, !view.text.utf8.elementsEqual(text.utf8) else { return }
        let caret = min(view.selectedRange.location, text.utf16.count)
        view.text = text
        view.selectedRange = NSRange(location: caret, length: 0)
    }
}
