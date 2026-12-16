import SwiftUI
import UIKit

enum DocumentRailMetrics {
    static let pageHorizontalPadding: CGFloat = ListsSpacing.s4
    static let leadingControlWidth: CGFloat = 28
    static let leadingControlGap: CGFloat = ListsSpacing.s3
    static let textRailOffset: CGFloat = leadingControlWidth + leadingControlGap
}

struct DocumentPageContent<Properties: View>: View {
    @Binding var title: String
    @Binding var bodyText: String
    @Binding var tags: [String]
    let item: Item
    let attachmentStore: ItemStore
    let editorMode: MarkdownEditorMode
    let showsLeadingControl: Bool
    let showTagField: Bool
    let tagFocusToken: Int
    let focusBridge: DocumentFocusBridge
    let onToggleDone: () -> Void
    let onTitleBeginEditing: () -> Void
    let onRequestDocumentLink: (DocumentLinkEditorSelection) -> Void
    let onRequestAttachment: (DocumentLinkEditorSelection, Data?) -> Void
    let onOpenAttachment: (String) -> Void
    let onOpenLink: (URL) -> Void
    let onFormatRequested: (MarkdownFormatPanelSession) -> Void
    let onTableSelectionChanged: (Bool) -> Void
    let onCopySelectionChanged: (Bool) -> Void
    let showsProperties: Bool
    let properties: Properties
    var previewContext = DocumentPreviewContext()
    var onPreviewLink: ((MarkdownInlineLink) -> Void)? = nil
    var onEditTags: () -> Void = {}
    var onEndEditingTags: () -> Void = {}
    var onNoteIconChange: (String?) -> Void = { _ in }

    var body: some View {
        VStack(alignment: .leading, spacing: showsProperties ? 12 : 5) {
            if item.type == .note && UIDevice.current.userInterfaceIdiom == .phone {
                NoteIconHeader(icon: item.noteEmoji, onChange: onNoteIconChange)
            }
            DocumentTitleRow(
                title: $title,
                item: item,
                showsLeadingControl: showsLeadingControl,
                monospace: editorMode == .raw,
                onToggleDone: onToggleDone,
                onTitleBeginEditing: onTitleBeginEditing,
                bridge: focusBridge
            )
            DocumentTagsRow(tags: $tags, focusToken: tagFocusToken,
                            isVisible: showTagField, alignsToLeadingControl: showsLeadingControl,
                            onEdit: onEditTags, onEndEditing: onEndEditingTags)
            if showsProperties {
                Divider()
                properties
            }
            DocumentBodyEditor(
                text: $bodyText,
                documentID: item.id,
                previewContext: previewContext,
                onPreviewLink: onPreviewLink,
                mode: editorMode,
                bridge: focusBridge,
                onRequestDocumentLink: onRequestDocumentLink,
                onRequestAttachment: onRequestAttachment,
                onOpenAttachment: onOpenAttachment,
                onOpenLink: onOpenLink,
                onRequestTags: onEditTags,
                onFormatRequested: onFormatRequested,
                onTableSelectionChanged: onTableSelectionChanged,
                onCopySelectionChanged: onCopySelectionChanged,
                leadingInset: DocumentRailMetrics.pageHorizontalPadding
            )
            // Keep the text on the same rail, with the margin inside UIKit
            // so wide tables can clip offscreen cells and still show handles.
            .padding(.leading, -DocumentRailMetrics.pageHorizontalPadding)
            .overlay(alignment: .topLeading) {
                if bodyText.isEmpty {
                    Text(item.type == .note ? "Start writing…" : "Add Notes")
                        .foregroundStyle(Color(uiColor: .placeholderText))
                        .padding(.top, 10)
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)
                }
            }
        }
        .padding(.horizontal, DocumentRailMetrics.pageHorizontalPadding)
        .padding(.top, 12)
        .padding(.bottom, 48)
    }
}

struct DocumentTitleRow: View {
    @Binding var title: String
    let item: Item
    let showsLeadingControl: Bool
    let monospace: Bool
    let onToggleDone: () -> Void
    let onTitleBeginEditing: () -> Void
    let bridge: DocumentFocusBridge

    var body: some View {
        HStack(alignment: .top, spacing: DocumentRailMetrics.leadingControlGap) {
            if showsLeadingControl {
                doneCheckbox
            }
            DocumentTitleField(
                text: $title,
                textColor: UIColor(item.isComplete ? ListsTokens.Foreground.secondary
                                                   : ListsTokens.Foreground.primary),
                monospace: monospace,
                placeholder: item.type.titlePlaceholder,
                onBeginEditing: onTitleBeginEditing,
                bridge: bridge
            )
        }
    }

    private var doneCheckbox: some View {
        Button {
            onToggleDone()
        } label: {
            Image(systemName: item.done ? "checkmark.circle.fill" : "circle")
                .font(.system(size: 22))
                .foregroundStyle(item.done ? ListsTokens.accent : ListsTokens.Foreground.tertiary)
                .frame(width: DocumentRailMetrics.leadingControlWidth, height: 28, alignment: .leading)
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(item.done ? "Mark not done" : "Mark done")
        .accessibilityIdentifier("document.checkbox")
    }
}

struct DocumentTagsRow: View {
    @Binding var tags: [String]
    let focusToken: Int
    let isVisible: Bool
    let alignsToLeadingControl: Bool
    var onEdit: () -> Void = {}
    var onEndEditing: () -> Void = {}

    var body: some View {
        if isVisible {
            TagInputView(tags: $tags, focusToken: focusToken, onEditingChanged: { editing in
                if !editing { onEndEditing() }
            })
                .accessibilityIdentifier("document.tags")
                .padding(.leading, alignsToLeadingControl ? DocumentRailMetrics.textRailOffset : 0)
        } else if !tags.isEmpty {
            Button(action: onEdit) {
                Text(tags.map { "#" + $0 }.joined(separator: " "))
                    .font(.subheadline).foregroundStyle(ListsTokens.tagAccent)
                    .frame(maxWidth: .infinity, minHeight: 32, alignment: .leading)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Edit tags")
            .accessibilityValue(tags.joined(separator: ", "))
            .accessibilityIdentifier("document.tags.edit")
            .padding(.leading, alignsToLeadingControl ? DocumentRailMetrics.textRailOffset : 0)
        }
    }
}

struct NoteIconHeader: View {
    let icon: String?
    let onChange: (String?) -> Void
    @State private var input = ""
    @State private var picking = false

    static func height(for icon: String?) -> CGFloat { icon == nil ? 44 : 64 }

    var body: some View {
        HStack(spacing: 16) {
            Button { picking.toggle() } label: {
                if let icon {
                    Text(icon).font(.system(size: 52))
                } else {
                    Label("Add Icon", systemImage: "face.smiling")
                        .font(.subheadline).foregroundStyle(.secondary)
                }
            }
            .buttonStyle(.plain)
            .frame(height: Self.height(for: icon))
            .accessibilityLabel(icon.map { "Change icon, " + $0 } ?? "Add Icon")
            .accessibilityIdentifier("document.icon.choose")

            if picking {
                if icon != nil {
                    Button("Remove", role: .destructive) {
                        picking = false
                        onChange(nil)
                    }
                    .accessibilityIdentifier("document.icon.remove")
                }
                Button("Cancel") { picking = false }
                    .accessibilityIdentifier("document.icon.cancel")
            }
        }
        .background {
            EmojiInputField(text: $input, isFocused: $picking)
                .frame(width: 1, height: 1).opacity(0).allowsHitTesting(false).accessibilityHidden(true)
        }
        .onChange(of: input) { _, value in
            if Item.isNoteEmoji(value) { onChange(value) }
            input = ""
        }
    }
}
