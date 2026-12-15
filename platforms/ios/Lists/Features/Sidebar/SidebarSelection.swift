/// Keep only identity in the sidebar. A renamed or rearranged list stays
/// selected and edits always use the current store value.
enum SidebarSelection: Hashable, Sendable {
    case smart(SmartList)
    case unpinned(SmartList)
    case list(String)
    case recentlyDeleted
    case page(LibraryPage)

    static func resolved(
        _ selection: SidebarSelection?, in lists: [ItemList],
        defaultList: ItemList?, visible: [SmartList], choosingDestination: Bool
    ) -> Self {
        if let selection {
            switch selection {
            case .list(let id) where lists.contains(where: { $0.id == id && $0.deletedAt == nil }):
                return selection
            case .unpinned(let list):
                return visible.contains(list) ? .smart(list) : selection
            case .page:
                return selection
            case .smart(let list) where visible.contains(list):
                return selection
            case .recentlyDeleted where !choosingDestination:
                return selection
            default:
                break
            }
        }
        if let defaultList, lists.contains(where: { $0.id == defaultList.id && $0.deletedAt == nil }) {
            return .list(defaultList.id)
        }
        if let first = lists.first(where: { $0.deletedAt == nil }) { return .list(first.id) }
        return .smart(visible.first ?? .all)
    }
}
