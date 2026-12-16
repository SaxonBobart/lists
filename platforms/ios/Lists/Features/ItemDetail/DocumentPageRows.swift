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
    var onEditSchedule: () -> Void = {}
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
            if showsProperties && UIDevice.current.userInterfaceIdiom == .phone {
                properties
                Divider()
            }
            DocumentTitleRow(
                title: $title,
                item: item,
                showsLeadingControl: showsLeadingControl,
                monospace: editorMode == .raw,
                onToggleDone: onToggleDone,
                onTitleBeginEditing: onTitleBeginEditing,
                bridge: focusBridge,
                onNoteIconChange: onNoteIconChange
            )
            if UIDevice.current.userInterfaceIdiom == .phone {
                PhoneItemFacts(item: item, identifier: "document.schedule", onEdit: onEditSchedule)
                    .padding(.leading, showsLeadingControl ? DocumentRailMetrics.textRailOffset : 0)
            }
            DocumentTagsRow(tags: $tags, focusToken: tagFocusToken,
                            isVisible: showTagField, alignsToLeadingControl: showsLeadingControl,
                            onEdit: onEditTags, onEndEditing: onEndEditingTags)
            if showsProperties && (UIDevice.current.userInterfaceIdiom != .phone || item.type != .note) {
                Divider()
                if UIDevice.current.userInterfaceIdiom != .phone { properties }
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
    var onNoteIconChange: (String?) -> Void = { _ in }

    var body: some View {
        HStack(alignment: .top, spacing: DocumentRailMetrics.leadingControlGap) {
            if showsLeadingControl {
                doneCheckbox
            } else if item.type == .note && UIDevice.current.userInterfaceIdiom == .phone {
                // Match the first line of the inset-free title, even when it wraps.
                let font = DocumentTitleField.titleFont(monospace: monospace)
                let textCenter = font.ascender - font.capHeight / 2
                NoteIconButton(icon: item.noteEmoji, onChange: onNoteIconChange)
                    .offset(y: textCenter - ItemRowMetrics.glyphWidth / 2)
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

struct PhoneItemFacts: View {
    let item: Item
    let identifier: String
    let onEdit: () -> Void

    var body: some View {
        if ItemFactChips.hasFacts(for: item) {
            let facts = ItemFactChips(item: item, isOverdue: item.isOverdue())
            if item.due != nil {
                Button(action: onEdit) {
                    facts.frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityHint("Edit date and time")
                .accessibilityIdentifier(identifier)
            } else {
                facts
            }
        }
    }
}

struct DocumentTagsRow: View {
    @Binding var tags: [String]
    let focusToken: Int
    let isVisible: Bool
    let alignsToLeadingControl: Bool
    var identifier = "document.tags"
    var onEdit: () -> Void = {}
    var onEndEditing: () -> Void = {}

    var body: some View {
        if isVisible {
            TagInputView(tags: $tags, focusToken: focusToken, onEditingChanged: { editing in
                if !editing { onEndEditing() }
            })
                .accessibilityIdentifier(identifier)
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
            .accessibilityIdentifier(identifier + ".edit")
            .padding(.leading, alignsToLeadingControl ? DocumentRailMetrics.textRailOffset : 0)
        }
    }
}

private struct NoteIconButton: View {
    let icon: String?
    let onChange: (String?) -> Void
    @State private var input = ""
    @State private var picking = false

    var body: some View {
        Button { picking.toggle() } label: {
            NoteGlyph(icon: icon)
                .frame(width: ItemRowMetrics.hitWidth, height: ItemRowMetrics.hitWidth)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .padding(ItemRowMetrics.hitInset)
        .accessibilityLabel(icon.map { "Change icon, " + $0 } ?? "Add Icon")
        .accessibilityIdentifier("document.icon.choose")
        .contextMenu {
            if icon != nil {
                Button("Remove Icon", systemImage: "minus.circle", role: .destructive) {
                    picking = false
                    onChange(nil)
                }
                .accessibilityIdentifier("document.icon.remove")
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
