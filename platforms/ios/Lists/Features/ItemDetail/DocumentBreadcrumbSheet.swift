import SwiftUI

/// The consecutive documents on this path stop at a list or another
/// destination. Following a family link can then return to an open page
/// without pushing a second copy or jumping over an intervening list.
struct DocumentTrail: Hashable {
    private(set) var ids: [UUID] = []

    func appending(_ id: UUID) -> Self {
        Self(ids: ids + [id])
    }

    func stepsBack(to id: UUID, pathCount: Int) -> Int? {
        guard let index = ids.lastIndex(of: id) else { return nil }
        let distance = ids.count - index
        return distance <= pathCount ? distance : nil
    }
}

/// Navigation value for the breadcrumb menu. It pushes another item's document
/// page onto the hosting detail stack.
struct BreadcrumbDestination: Hashable {
    let id: UUID
    let heading: String?
    var trail = DocumentTrail()

    init(id: UUID, heading: String? = nil) {
        self.id = id
        self.heading = heading
    }
}

struct DocumentBreadcrumbSheet: View {
    let current: Item
    let ancestors: [Item]
    let children: [Item]
    let onSelect: (UUID) -> Void
    let onDone: () -> Void

    var body: some View {
        NavigationStack {
            List {
                ForEach(Array(ancestors.enumerated()), id: \.element.id) { index, ancestor in
                    Button {
                        onSelect(ancestor.id)
                    } label: {
                        breadcrumbRow(ancestor, depth: index, isCurrent: false)
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("document.breadcrumb.ancestor.\(ancestor.id.uuidString.lowercased())")
                }

                breadcrumbRow(current, depth: ancestors.count, isCurrent: true)
                    .accessibilityIdentifier("document.breadcrumb.current")

                ForEach(children) { child in
                    Button {
                        onSelect(child.id)
                    } label: {
                        breadcrumbRow(child, depth: ancestors.count + 1, isCurrent: false)
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("document.breadcrumb.child.\(child.id.uuidString.lowercased())")
                }
            }
            .navigationTitle("Related Items")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Done", action: onDone)
                        .tint(ListsTokens.neutralControlTint)
                        .accessibilityIdentifier("document.breadcrumb.done")
                }
            }
        }
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
    }

    private func breadcrumbRow(_ item: Item, depth: Int, isCurrent: Bool) -> some View {
        HStack(spacing: 8) {
            if depth > 0 {
                Spacer().frame(width: CGFloat(min(5, depth)) * 12)
                Image(systemName: "arrow.turn.down.right")
                    .font(.footnote)
                    .foregroundStyle(.tertiary)
            }
            Text(label(for: item))
                .foregroundStyle(isCurrent ? ListsTokens.Foreground.secondary
                                           : ListsTokens.Foreground.primary)
            Spacer()
            if isCurrent {
                Text("Current")
                    .font(.footnote)
                    .foregroundStyle(.tertiary)
            }
        }
        .contentShape(Rectangle())
    }

    private func label(for item: Item) -> String {
        item.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            ? "Untitled"
            : item.title
    }
}
