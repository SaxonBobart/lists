import Foundation

struct ListEditDraft: Equatable {
    var name: String
    var icon: String
    var color: ItemList.ListColor
    var parentId: String?

    var trimmedName: String {
        name.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    func hasChanges(from initial: Self) -> Bool {
        trimmedName != initial.trimmedName || icon != initial.icon
            || color != initial.color || parentId != initial.parentId
    }

    /// A list editor owns four fields. Copy the current list so that edits
    /// to appearance cannot discard saved views, schema or section identity.
    func makeList(existing: ItemList?, since initial: Self? = nil,
                  now: Date = .now, nextPosition: Double) -> ItemList {
        guard var updated = existing else {
            return ItemList(id: Self.newListId(), name: trimmedName, icon: icon, color: color,
                            createdAt: now, modifiedAt: now, position: nextPosition,
                            parentId: parentId, lamport: 1)
        }
        if initial?.trimmedName != trimmedName { updated.name = trimmedName }
        if initial?.icon != icon { updated.icon = icon }
        if initial?.color != color { updated.color = color }
        if initial == nil || initial?.parentId != parentId { updated.parentId = parentId }
        updated.modifiedAt = now
        updated.lamport += 1
        return updated
    }

    private static func newListId() -> String {
        UUID().uuidString.replacingOccurrences(of: "-", with: "").lowercased()
    }
}
