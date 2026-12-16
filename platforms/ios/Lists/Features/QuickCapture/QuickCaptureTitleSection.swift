import SwiftUI

/// Capture uses the same title, source and keyboard as the saved page. A
/// task can stay a single line, but changing type never hides written text.
struct QuickCaptureTitleSection: View {
    @Binding var draft: QuickCaptureDraft
    let bridge: DocumentFocusBridge
    let session: CaptureEditingSession
    @Binding var tagFocusToken: Int
    let onEditSchedule: () -> Void
    let onBeginTitle: () -> Void
    let onFormat: (MarkdownFormatPanelSession) -> Void
    @State private var didOpenBody = false
    @State private var pendingCaret: Int?

    @ScaledMetric(relativeTo: .title2) private var symbolSize = 24
    private var bodyInset: CGFloat { draft.selectedType == .note ? 0 : symbolSize + 10 }
    private var handleMargin: CGFloat { max(0, DocumentRailMetrics.pageHorizontalPadding - bodyInset) }
    private var isPhone: Bool { UIDevice.current.userInterfaceIdiom == .phone }
    private var showsBody: Bool {
        (!isPhone && draft.selectedType == .note) || didOpenBody || !draft.notes.isEmpty
    }

    var body: some View {
        Section {
            VStack(alignment: .leading, spacing: 0) {
                HStack(alignment: .top, spacing: 10) {
                    if draft.selectedType != .note {
                        Image(systemName: draft.selectedType == .event ? "calendar" : "circle")
                            .font(.title2)
                            .foregroundStyle(.tertiary)
                            .frame(width: symbolSize)
                            .accessibilityHidden(true)
                    }
                    DocumentTitleField(
                        text: $draft.title,
                        textColor: .label,
                        placeholder: draft.selectedType == .note ? "Title" : draft.selectedType.titlePlaceholder,
                        onBeginEditing: onBeginTitle,
                        bridge: bridge,
                        identifier: "quickcapture.title",
                        submitsTitle: !showsBody,
                        onMultilinePaste: paste
                    )
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .padding(.vertical, 4)

                if isPhone {
                    PhoneItemFacts(item: draft.makeItem(), identifier: "quickcapture.schedule", onEdit: onEditSchedule)
                        .padding(.leading, bodyInset)
                    DocumentTagsRow(tags: $draft.tags, focusToken: tagFocusToken, isVisible: tagFocusToken > 0,
                                    alignsToLeadingControl: false, identifier: "quickcapture.tags",
                                    onEdit: { bridge.endEditing(); tagFocusToken += 1 },
                                    onEndEditing: { tagFocusToken = 0 })
                        .padding(.leading, bodyInset)
                }
                if showsBody {
                    DocumentBodyEditor(
                        text: $draft.notes,
                        stagedAttachments: session.attachments.previews,
                        bridge: bridge,
                        onRequestDocumentLink: { selection in
                            session.requestLink(selection)
                            bridge.endEditing()
                        },
                        onRequestAttachment: { selection, data in
                            session.requestAttachment(selection, image: data)
                            bridge.endEditing()
                        },
                        onFormatRequested: onFormat,
                        minHeight: draft.selectedType == .note && !isPhone ? 162 : 74,
                        leadingInset: bodyInset + handleMargin,
                        identifier: "quickcapture.body",
                        showsDismiss: true
                    )
                    .padding(.leading, -handleMargin)
                    .accessibilityLabel("Notes")
                    .overlay(alignment: .topLeading) {
                        if !isPhone && draft.notes.isEmpty {
                            Text(draft.selectedType == .note ? "Start writing…" : "Notes")
                                .foregroundStyle(Color(uiColor: .placeholderText))
                                .padding(.top, 10)
                                .padding(.leading, bodyInset)
                                .accessibilityHidden(true)
                                .allowsHitTesting(false)
                        }
                    }
                    .task(id: pendingCaret) {
                        guard let pendingCaret else { return }
                        await Task.yield()
                        guard !Task.isCancelled else { return }
                        bridge.focusBody(range: NSRange(location: pendingCaret, length: 0))
                        self.pendingCaret = nil
                    }
                }
            }

            if !showsBody && !isPhone {
                Button {
                    didOpenBody = true
                    pendingCaret = 0
                } label: {
                    DetailFormRowLabel(title: "Add Notes", subtitle: nil, systemImage: "note.text")
                }
                .foregroundStyle(.secondary)
                .accessibilityIdentifier("quickcapture.notes.add")
            }
        }
    }

    private func paste(_ replacement: String, range: NSRange) -> Bool {
        guard let offset = draft.insertMultilineTitle(replacement, in: range) else { return false }
        // An existing editor must receive the pasted text before focus moves
        // to the new caret position. A newly mounted editor reads the draft.
        if let body = bridge.bodyView, body.text != draft.notes { bridge.replaceBody(draft.notes) }
        didOpenBody = true
        pendingCaret = offset
        return true
    }
}
