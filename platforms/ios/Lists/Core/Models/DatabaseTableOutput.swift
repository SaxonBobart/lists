import Foundation

/// A flat copy of the columns and matching rows on screen. The table is
/// already filtered, ordered and grouped. Never query the whole library here.
struct DatabaseTableOutput: Sendable {
    struct Column: Equatable, Sendable {
        let name: String
        let numeric: Bool
    }

    let columns: [Column]
    let rows: [[String]]

    init(groups: [DatabaseQuery.Group], list: ItemList, view: DatabaseView, fields: [DatabaseField]) {
        let keys = view.visibleColumns(fields: fields)
        let visible = keys.map { key in fields.first { $0.key == key } }
        columns = keys.enumerated().map { index, key in
            Column(name: DatabaseSchema.label(key, fields: fields), numeric: visible[index]?.kind == .number)
        }

        var result = [[String]]()
        for group in groups {
            for row in group.rows where !row.isContext && row.item.listId == list.id && row.item.deletedAt == nil {
                let item = row.item
                result.append(keys.enumerated().map { index, key in
                    if let field = visible[index] {
                        guard let raw = DatabaseSchema.property(field, in: item)?.value else { return "" }
                        if field.kind == .date, let date = ISO8601.date(from: raw) {
                            return ISO8601.localDayString(from: date)
                        }
                        return DatabaseSchema.display(raw, field: field)
                    }
                    if key == "date", item.dueAllDay, let due = item.due {
                        return ISO8601.localDayString(from: due)
                    }
                    if key == "done", item.type != .task && !(item.type == .event && item.completable) {
                        return ""
                    }
                    let raw = DatabaseSchema.raw(key, item: item, list: list, fields: fields)
                    switch key {
                    case "type", "priority": return raw.capitalized
                    case "done", "flag": return raw == "true" ? "Yes" : "No"
                    default: return raw
                    }
                })
            }
        }
        rows = result
    }

    struct CSV: Sendable {
        let data: Data
        let protectedCells: Int
    }

    /// Quote every field, including headings. A spreadsheet can interpret
    /// text as a formula even inside quotes. Mark such text explicitly and
    /// keep validated negative numbers numeric.
    func csv() -> CSV {
        var bytes = Data()
        var protected = 0
        func append(_ row: [String], header: Bool = false) {
            for (index, cell) in row.enumerated() {
                if index > 0 { bytes.append(0x2C) }
                bytes.append(0x22)
                if Self.needsTextPrefix(cell), header || !columns[index].numeric || DatabaseSchema.number(cell) == nil {
                    bytes.append(0x27)
                    protected += 1
                }
                bytes.append(contentsOf: cell.replacingOccurrences(of: "\"", with: "\"\"").utf8)
                bytes.append(0x22)
            }
            bytes.append(contentsOf: [0x0D, 0x0A])
        }
        append(columns.map(\.name), header: true)
        for row in rows { append(row) }
        return CSV(data: bytes, protectedCells: protected)
    }

    private static func needsTextPrefix(_ text: String) -> Bool {
        for scalar in text.unicodeScalars {
            if CharacterSet.controlCharacters.contains(scalar) || scalar == "\u{feff}" { return true }
            if CharacterSet.whitespacesAndNewlines.contains(scalar) { continue }
            return "=+-@＝＋－＠".unicodeScalars.contains(scalar)
        }
        return false
    }
}
