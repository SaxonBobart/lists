import SwiftUI
import UIKit

/// Reserve the same heights that the hosted rows use. Body type scales with
/// the rest of the editor. There is no inner scroll view.
struct PreviewRowMetrics: Equatable {
    let standard: CGFloat
    let detailed: CGFloat

    init(traits: UITraitCollection? = nil) {
        let body = UIFont.preferredFont(forTextStyle: .body, compatibleWith: traits).lineHeight
        let footnote = UIFont.preferredFont(forTextStyle: .footnote, compatibleWith: traits).lineHeight
        standard = max(46, ceil(body + 18))
        detailed = max(60, ceil(body + footnote + 20))
    }

    func height(for preview: DocumentPreview) -> CGFloat {
        if preview.isMissing { return detailed }
        var value: CGFloat = preview.header == nil ? 0 : standard
        if preview.rows.isEmpty { value += standard }
        for row in preview.rows { value += row.subtitle == nil ? standard : detailed }
        return value
    }
}

struct MarkdownDocumentPreview: View {
    let block: DocumentPreviewBlock
    let card: DocumentPreview
    let metrics: PreviewRowMetrics
    let perform: (DocumentPreviewAction) -> Void

    private var prefix: String { "markdown.preview.\(block.range.location)" }
    private var color: Color { ListsTokens.listColor(card.tint) }

    var body: some View {
        VStack(spacing: 0) {
            if card.isMissing {
                HStack(spacing: 0) {
                    Button { perform(.replace) } label: {
                        HStack(spacing: 0) {
                            Image(systemName: "exclamationmark.triangle")
                                .foregroundStyle(.secondary).frame(width: 44)
                            lines(block.label, subtitle: "Unavailable · Choose another item")
                        }
                        .contentShape(Rectangle())
                    }
                    .accessibilityIdentifier(prefix + ".repair")
                    options
                }
                .frame(height: metrics.detailed)
            } else {
                if let header = card.header {
                    HStack(spacing: 0) {
                        Button { perform(.open(block.target)) } label: {
                            HStack(spacing: 6) {
                                Image(systemName: "list.bullet")
                                    .font(.body.weight(.medium)).foregroundStyle(color).frame(width: 38)
                                Text(header.title).font(.headline).lineLimit(1)
                                Spacer(minLength: 0)
                                Text(header.count, format: .number).font(.subheadline).foregroundStyle(.secondary)
                                Image(systemName: "chevron.forward").font(.caption.weight(.semibold)).foregroundStyle(.tertiary)
                            }
                            .frame(maxHeight: .infinity)
                            .contentShape(Rectangle())
                        }
                        .accessibilityLabel("Open \(header.title)")
                        .accessibilityValue(Text(header.count, format: .number))
                        .accessibilityIdentifier(prefix + ".openlist")
                        options
                    }
                    .frame(height: metrics.standard)
                    if card.rows.isEmpty {
                        Text("No other items").font(.subheadline).foregroundStyle(.secondary)
                            .frame(maxWidth: .infinity, alignment: .leading).padding(.leading, 44)
                            .frame(height: metrics.standard)
                    }
                }
                ForEach(card.rows) { row in
                    rowView(row)
                        .frame(height: row.subtitle == nil ? metrics.standard : metrics.detailed)
                        .overlay(alignment: .top) {
                            if card.header != nil { Divider().padding(.leading, 44) }
                        }
                }
            }
        }
        .buttonStyle(.plain)
        .background(Color(uiColor: .secondarySystemGroupedBackground))
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(Color(uiColor: .separator).opacity(0.65), lineWidth: 0.5)
                .allowsHitTesting(false)
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier(prefix)
    }

    private func rowView(_ row: DocumentPreview.Row) -> some View {
        let rowID = prefix + ".row." + row.id.uuidString.lowercased()
        return HStack(spacing: 0) {
            if row.canComplete {
                Button { perform(.toggle(row.id)) } label: {
                    Image(systemName: row.done ? "checkmark.circle.fill" : "circle")
                        .font(.title2).foregroundStyle(row.done ? ListsTokens.accent : ListsTokens.Foreground.tertiary)
                        .frame(width: 44).frame(maxHeight: .infinity, alignment: .top)
                        .padding(.top, row.subtitle == nil ? (metrics.standard - 26) / 2 : 9)
                        .contentShape(Rectangle())
                }
                .accessibilityLabel(row.done ? "Mark \(row.title) incomplete" : "Complete \(row.title)")
                .accessibilityHint("Changes the original item.")
                .accessibilityIdentifier(rowID + ".toggle")
            }
            Button { perform(.open(.item(row.id))) } label: {
                HStack(spacing: 0) {
                    if !row.canComplete {
                        Image(systemName: row.type == .note ? "doc.text" : "calendar")
                            .foregroundStyle(color).frame(width: 44)
                    }
                    lines(row.title, subtitle: row.subtitle, done: row.done)
                    if card.header != nil { Spacer(minLength: 12) }
                }
                .frame(maxHeight: .infinity)
                .contentShape(Rectangle())
            }
            .accessibilityHint("Opens the original item.")
            .accessibilityIdentifier(rowID + ".open")
            if card.header == nil { options }
        }
    }

    private func lines(_ title: String, subtitle: String?, done: Bool = false) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).font(.body).foregroundStyle(done ? .secondary : .primary)
            if let subtitle { Text(subtitle).font(.footnote).foregroundStyle(.secondary) }
        }
        .lineLimit(1)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var options: some View {
        Menu {
            if !card.isMissing {
                Button("Show as Link", systemImage: "link") { perform(.showLink) }
                    .accessibilityIdentifier(prefix + ".link")
            }
            Button("Change Preview", systemImage: "arrow.triangle.2.circlepath") { perform(.replace) }
                .accessibilityIdentifier(prefix + ".change")
            Button("Remove Reference", systemImage: "minus.circle", role: .destructive) { perform(.remove) }
                .accessibilityIdentifier(prefix + ".remove")
        } label: {
            Image(systemName: "ellipsis").font(.body.weight(.medium)).foregroundStyle(.secondary)
                .frame(width: 44, height: 44).contentShape(Rectangle())
        }
        .accessibilityLabel("Preview Options")
        .accessibilityIdentifier(prefix + ".options")
    }
}

@MainActor final class MarkdownPreviewOverlayController {
    private weak var textView: UITextView?
    private var hosts: [Int: UIHostingController<MarkdownDocumentPreview>] = [:]
    private var refreshing = false
    var onAction: ((DocumentPreviewBlock, DocumentPreviewAction) -> Void)?

    init(textView: UITextView) { self.textView = textView }

    func refresh() {
        guard !refreshing, let textView, let storage = textView.textStorage as? MarkdownStyler else { return }
        refreshing = true
        defer { refreshing = false }
        let visible = storage.previewBlocks
        for key in Array(hosts.keys) where visible[key] == nil {
            hosts.removeValue(forKey: key)?.view.removeFromSuperview()
        }
        guard !visible.isEmpty else { return }
        let metrics = storage.previewMetrics
        let inset = textView.textContainerInset
        for (key, block) in visible {
            guard let card = storage.previewCards[block.target], let height = storage.mediaHeight(at: key),
                  key < storage.length else { continue }
            let layout = textView.layoutManager
            let glyph = layout.glyphIndexForCharacter(at: key)
            guard glyph < layout.numberOfGlyphs else { continue }
            let line = layout.lineFragmentRect(forGlyphAt: glyph, effectiveRange: nil)
            if hosts[key]?.rootView.block != block || hosts[key]?.rootView.card != card
                || hosts[key]?.rootView.metrics != metrics {
                let content = MarkdownDocumentPreview(block: block, card: card, metrics: metrics) { [weak self] action in
                    guard let self, let view = self.textView, block.matches(view.textStorage.string) else { return }
                    self.onAction?(block, action)
                }
                if let existing = hosts[key] {
                    existing.rootView = content
                } else {
                    let host = UIHostingController(rootView: content)
                    host.view.backgroundColor = .clear
                    host.view.accessibilityIdentifier = "markdown.preview.overlay.\(key)"
                    textView.addSubview(host.view)
                    hosts[key] = host
                }
            }
            hosts[key]?.view.frame = CGRect(x: inset.left, y: line.minY + inset.top + 4,
                                            width: max(1, textView.bounds.width - inset.left - inset.right),
                                            height: height - 8)
        }
    }
}
