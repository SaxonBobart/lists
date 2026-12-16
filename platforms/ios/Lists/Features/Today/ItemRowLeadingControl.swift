import SwiftUI

struct ItemRowLeadingControl: View {
    let item: Item
    let onToggle: () -> Void
    let onShowDetail: () -> Void
    let onEditEventTime: () -> Void
    var eventShowsCompletion = true

    var body: some View {
        switch item.type {
        case .task:
            checkbox
        case .event where item.completable && eventShowsCompletion:
            checkbox
        case .event:
            eventIcon
        case .note:
            noteIcon
        }
    }

    private var noteIcon: some View {
        Button { onShowDetail() } label: {
            NoteGlyph(icon: item.noteEmoji)
        }
        .buttonStyle(.plain)
        .frame(width: ItemRowMetrics.hitWidth, height: ItemRowMetrics.hitWidth)
        .contentShape(Rectangle())
        .padding(ItemRowMetrics.hitInset)
        .accessibilityLabel("Open note")
        .accessibilityIdentifier("item.row.\(item.type.rawValue).\(item.id.uuidString).opennote")
    }

    private var checkbox: some View {
        Button(action: onToggle) {
            Group {
                if item.done {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.system(size: 22))
                        .foregroundStyle(ListsTokens.accent)
                } else {
                    Image(systemName: "circle")
                        .font(.system(size: 22, weight: .regular))
                        .foregroundStyle(ListsTokens.Foreground.tertiary)
                }
            }
            .frame(width: ItemRowMetrics.glyphWidth, height: ItemRowMetrics.glyphWidth, alignment: .leading)
            .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .frame(width: ItemRowMetrics.hitWidth, height: ItemRowMetrics.hitWidth)
        .contentShape(Rectangle())
        .padding(ItemRowMetrics.hitInset)
        .accessibilityLabel(item.done ? "Mark not done" : "Mark done")
        .accessibilityIdentifier("item.row.\(item.type.rawValue).\(item.id.uuidString).checkbox")
    }

    private var eventIcon: some View {
        Button { onEditEventTime() } label: {
            Image(systemName: "calendar")
                .font(.system(size: 22))
                .foregroundStyle(ListsTokens.Foreground.tertiary)
                .frame(width: ItemRowMetrics.glyphWidth, height: ItemRowMetrics.glyphWidth, alignment: .leading)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .frame(width: ItemRowMetrics.hitWidth, height: ItemRowMetrics.hitWidth)
        .contentShape(Rectangle())
        .padding(ItemRowMetrics.hitInset)
        .accessibilityLabel("Edit event time")
        .accessibilityIdentifier("item.row.\(item.type.rawValue).\(item.id.uuidString).eventtime")
    }


}

struct NoteGlyph: View {
    let icon: String?

    var body: some View {
        Group {
            if let emoji = icon {
                Text(emoji).font(.system(size: 30)).fixedSize().frame(width: ItemRowMetrics.glyphWidth)
            } else {
                Image(systemName: "text.document.fill")
                    .font(.system(size: 22))
                    .foregroundStyle(ListsTokens.Foreground.tertiary)
            }
        }
        .frame(width: ItemRowMetrics.glyphWidth, height: ItemRowMetrics.glyphWidth, alignment: .leading)
        .contentShape(Rectangle())
    }
}
