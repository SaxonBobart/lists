import SwiftUI
import UIKit

/// Table cells and board columns may leave the viewport while the user
/// checks another row. Keep unfinished text with the view until they return.
@MainActor final class DatabaseEntryDrafts {
    @MainActor @Observable final class Draft {
        var title = ""
        var error: String?
    }
    private var values: [String: Draft] = [:]
    func draft(field: String?, group: String) -> Draft {
        let key = (field ?? "") + "/" + group
        if let value = values[key] { return value }
        let value = Draft()
        values[key] = value
        return value
    }
}

/// An inline draft belongs to its group. Clearing the native input before
/// starting a write leaves the next keystroke in a fresh, focused draft.
struct DatabaseInlineAddRow: View {
    let groupID: String
    @Bindable var draft: DatabaseEntryDrafts.Draft
    let onAdd: (String) async throws -> Void
    @State private var focused = false
    @State private var composing = false

    private var key: String { groupID.isEmpty ? "none" : groupID.lowercased() }
    private var ready: Bool { !draft.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    var body: some View {
        HStack(spacing: 8) {
            Button {
                if ready { submit(draft.title) } else { focused = true }
            } label: {
                Image(systemName: ready ? "checkmark.circle.fill" : "plus.circle.fill")
                    .font(.title3)
                    .foregroundStyle(focused || ready ? Color.accentColor : Color(.secondaryLabel))
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(composing)
            .padding(.horizontal, -8)
            .accessibilityLabel(ready ? "Add \(draft.title)" : "Enter a new item")
            .accessibilityIdentifier("database.item.submit.\(key)")
            DatabaseEntryField(text: $draft.title, focused: $focused, composing: $composing,
                               identifier: "database.item.inline.\(key)", onSubmit: submit)
                .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                .contentShape(Rectangle())
                .onTapGesture { focused = true }
        }
        .itemMutationErrorAlert($draft.error)
    }

    private func submit(_ typed: String) {
        let trimmed = typed.trimmingCharacters(in: .whitespacesAndNewlines)
        draft.title = ""
        guard !trimmed.isEmpty else { focused = false; return }
        focused = true
        Task {
            do { try await onAdd(trimmed) }
            catch {
                draft.title = draft.title.isEmpty ? trimmed : trimmed + " " + draft.title
                draft.error = error.localizedDescription
            }
        }
    }
}

/// Native text input owns Return. Both a proposed edit and a direct keyboard
/// insertion can deliver it. A multiline paste remains an editable title.
private struct DatabaseEntryField: UIViewRepresentable {
    @Binding var text: String
    @Binding var focused: Bool
    @Binding var composing: Bool
    let identifier: String
    let onSubmit: (String) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(parent: self) }

    func makeUIView(context: Context) -> PlaceholderTextView {
        let view = PlaceholderTextView()
        view.configureAsInlineField(font: .preferredFont(forTextStyle: .body),
                                    textColor: .label, placeholder: "New Item", placeholderColor: .secondaryLabel)
        view.adjustsFontForContentSizeCategory = true
        view.isScrollEnabled = true
        view.showsVerticalScrollIndicator = false
        view.autocorrectionType = .no
        view.returnKeyType = .default
        view.accessibilityLabel = "New Item"
        view.accessibilityIdentifier = identifier
        view.text = text
        view.delegate = context.coordinator
        view.onEndComposition = { [weak coordinator = context.coordinator] view in
            coordinator?.textViewDidChange(view)
        }
        view.handleLineBreaks = { [weak coordinator = context.coordinator] view, insertion in
            coordinator?.handleLineBreaks(view, range: view.selectedRange, replacement: insertion) == true
        }
        return view
    }

    func updateUIView(_ view: PlaceholderTextView, context: Context) {
        context.coordinator.parent = self
        if view.markedTextRange == nil, view.text != text { view.text = text }
        if focused && !view.isFirstResponder && view.window != nil { view.becomeFirstResponder() }
        if !focused && view.isFirstResponder { view.resignFirstResponder() }
    }

    func sizeThatFits(_ proposal: ProposedViewSize, uiView view: PlaceholderTextView, context: Context) -> CGSize? {
        guard let width = proposal.width, width > 0, width.isFinite else { return nil }
        let line = ceil(view.font?.lineHeight ?? 22)
        let fit = view.sizeThatFits(CGSize(width: width, height: .greatestFiniteMagnitude))
        return CGSize(width: width, height: min(2 * line + 1, max(line, ceil(fit.height))))
    }

    @MainActor final class Coordinator: NSObject, UITextViewDelegate {
        var parent: DatabaseEntryField
        init(parent: DatabaseEntryField) { self.parent = parent }

        func textViewDidBeginEditing(_ textView: UITextView) { parent.focused = true }
        func textViewDidEndEditing(_ textView: UITextView) {
            if parent.composing, textView.markedTextRange == nil { textViewDidChange(textView) }
            parent.focused = false
        }

        func textViewDidChange(_ textView: UITextView) {
            (textView as? PlaceholderTextView)?.refreshPlaceholder()
            parent.composing = textView.markedTextRange != nil
            if !parent.composing { parent.text = textView.text }
        }

        func textView(_ textView: UITextView, shouldChangeTextIn range: NSRange, replacementText text: String) -> Bool {
            !handleLineBreaks(textView, range: range, replacement: text)
        }

        func handleLineBreaks(_ view: UITextView, range: NSRange, replacement: String) -> Bool {
            guard view.markedTextRange == nil, replacement.contains(where: \.isNewline) else { return false }
            if replacement.count == 1 {
                let value = view.text ?? ""
                view.text = ""
                parent.onSubmit(value)
            } else {
                let inserted = String(replacement.map { $0.isNewline ? " " : $0 })
                let original = (view.text ?? "") as NSString
                guard range.location <= original.length, range.length <= original.length - range.location else { return true }
                view.text = original.replacingCharacters(in: range, with: inserted)
                view.selectedRange = NSRange(location: range.location + inserted.utf16.count, length: 0)
                parent.text = view.text
            }
            return true
        }
    }
}
