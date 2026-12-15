import AppIntents
import Foundation

/// Only a stable identifier is used to save. Two "Work" lists in different
/// folders stay distinct, even if someone renames the selected list later.
struct DestinationList: AppEntity {
    static let typeDisplayRepresentation: TypeDisplayRepresentation = "List"
    static var defaultQuery: DestinationListQuery { DestinationListQuery() }

    let id: String
    let name: String
    let path: String?

    var displayRepresentation: DisplayRepresentation {
        if let path { return DisplayRepresentation(title: "\(name)", subtitle: "\(path)") }
        return DisplayRepresentation(title: "\(name)")
    }

    static func choices(in lists: [ItemList]) -> [Self] {
        var ancestors: [String] = []
        return ListHierarchy.flattenedRows(in: lists, expanded: { _ in true }).map { row in
            ancestors = Array(ancestors.prefix(row.depth))
            let parent = ancestors.isEmpty ? nil : ancestors.joined(separator: " › ")
            ancestors.append(row.list.name)
            return Self(id: row.list.id, name: row.list.name, path: parent)
        }
    }
}

struct DestinationListQuery: EntityStringQuery {
    @Dependency private var library: ShortcutLibrary

    init() {}
    init(library: ShortcutLibrary) { self.library = library }

    func entities(for identifiers: [String]) async throws -> [DestinationList] {
        let choices = try await suggestedEntities()
        let byID = Dictionary(choices.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        return identifiers.compactMap { byID[$0] }
    }

    func suggestedEntities() async throws -> [DestinationList] {
        let lists = try await library.availableLists()
        return DestinationList.choices(in: lists)
    }

    func entities(matching string: String) async throws -> [DestinationList] {
        let query = string.trimmingCharacters(in: .whitespacesAndNewlines)
        let choices = try await suggestedEntities()
        guard !query.isEmpty else { return choices }
        let exact = choices.filter { $0.name.localizedCaseInsensitiveCompare(query) == .orderedSame }
        if !exact.isEmpty { return exact }
        return choices.filter { $0.name.localizedStandardContains(query) || $0.path?.localizedStandardContains(query) == true }
    }
}
