import Foundation

/// A read-only review. Incoming headings and cells never become Markdown
/// source, reserved metadata, notifications, links to local files or actions.
struct DatabaseTableInput: Sendable {
    enum Format: String, CaseIterable, Sendable {
        case csv = "CSV", tsv = "Tab-separated", markdown = "Markdown"

        init?(fileExtension: String) {
            switch fileExtension.lowercased() {
            case "csv": self = .csv
            case "tsv", "tab": self = .tsv
            case "md", "markdown": self = .markdown
            default: return nil
            }
        }
    }

    /// Text is intentionally the default, even for codes that look numeric.
    /// A skipped column is never written to a file.
    struct Selection: Equatable, Sendable {
        var name: String
        var title: Int
        var columns: [DatabaseField.Kind?]
    }

    struct Failure: LocalizedError, Equatable {
        let message: String
        var errorDescription: String? { message }
        init(_ message: String) { self.message = message }
    }

    static let maxBytes = PortableMarkdown.byteLimit
    static let maxRows = 1_000
    static let maxColumns = 40
    private static let rowsLimit = Failure("Import up to 1,000 items at a time. Split this table into smaller files.")
    private static let columnsLimit = Failure("Import up to 40 columns at a time. Remove some columns and try again.")
    private static let invalidMarkdown = Failure("Include just one Markdown table with headings and a divider row.")
    static let tooLarge = Failure("Choose a table no larger than 4 MB.")
    static let invalidFile = Failure("Choose a UTF-8 CSV, tab-separated text or Markdown file.")

    let format: Format
    let headings: [String]
    let rows: [[String]]

    init(source: String, format specifiedFormat: Format? = nil) throws {
        guard source.utf8.count <= Self.maxBytes else { throw Self.tooLarge }
        guard !source.utf8.contains(0) else { throw Self.invalidFile }
        let cleaned = PasteHandler.normalizeLineEndings(source)
        let format = specifiedFormat ?? Self.detect(cleaned)
        let table: [[String]]
        switch format {
        case .markdown:
            table = try Self.markdownRows(in: cleaned)
        case .csv, .tsv:
            do {
                table = try PasteHandler.delimitedRows(cleaned, separator: format == .csv ? "," : "\t",
                                                      maxRows: Self.maxRows + 1, maxColumns: Self.maxColumns)
            } catch PasteHandler.DelimitedError.rows {
                throw Self.rowsLimit
            } catch PasteHandler.DelimitedError.columns {
                throw Self.columnsLimit
            } catch {
                throw Failure("Check the quotation marks. Inside a quoted value, write two quotes to include a single quote.")
            }
        }
        guard let header = table.first, table.count > 1, !header.isEmpty else {
            throw Failure("Include column headings followed by at least one item.")
        }
        guard specifiedFormat != nil || header.count > 1 || format == .markdown || format == .csv && cleaned.hasPrefix("\"") else {
            throw Failure("Separate columns with commas, tabs or Markdown table dividers.")
        }
        guard header.count <= Self.maxColumns else { throw Self.columnsLimit }
        let headings = header.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
        var names = Set<String>()
        for (index, name) in headings.enumerated() {
            guard !name.isEmpty, name.utf8.count <= 256, !name.contains(where: \.isNewline) else {
                throw Failure("Give column \(index + 1) a short, single-line heading.")
            }
            guard names.insert(DatabaseSchema.normalized(name)).inserted else {
                throw Failure("Column \(index + 1) repeats an earlier heading. Use a different name.")
            }
        }
        for (index, row) in table.dropFirst().enumerated() {
            guard row.count == header.count else {
                throw Failure("Item \(index + 1) has \(row.count) columns. The headings have \(header.count).")
            }
            guard !row.contains(where: { $0.utf8.count > 32_768 }) else {
                throw Failure("Item \(index + 1) has a cell longer than 32 KB. Shorten it before importing.")
            }
        }
        self.format = format
        self.headings = headings
        rows = Array(table.dropFirst())
    }

    func selection(named name: String = "") -> Selection {
        let title = headings.firstIndex { DatabaseSchema.normalized($0) == "title" } ?? 0
        return .init(name: name, title: title, columns: Array(repeating: .text, count: headings.count))
    }

    /// If another column supplies note titles, keep the original Title
    /// under its own unambiguous heading in the preview and future exports.
    func propertyName(at index: Int) -> String {
        let name = headings[index]
        guard DatabaseSchema.normalized(name) == "title" else { return name }
        let existing = Set(headings.map(DatabaseSchema.normalized))
        var suffix = 2
        while existing.contains(DatabaseSchema.normalized("\(name) (\(suffix))")) { suffix += 1 }
        return "\(name) (\(suffix))"
    }

    private static func detect(_ text: String) -> Format {
        let lines = text.split(separator: "\n", maxSplits: 2, omittingEmptySubsequences: true)
        if lines.count > 1, lines[1].contains("|"), lines[1].contains("-"),
           lines[1].allSatisfy({ $0.isWhitespace || "|:-".contains($0) }) {
            return .markdown
        }
        // A quoted comma in a spreadsheet heading is not a separator.
        var quoted = false
        for scalar in text.unicodeScalars {
            if scalar == "\"" { quoted.toggle() }
            if quoted { continue }
            if scalar == "\t" { return .tsv }
            if scalar == "\n" { break }
        }
        return .csv
    }

    private static func markdownRows(in source: String) throws -> [[String]] {
        let text = source.trimmingCharacters(in: .whitespacesAndNewlines)
        let lines = text.split(separator: "\n", maxSplits: maxRows + 2, omittingEmptySubsequences: false)
        guard lines.count <= maxRows + 2 else { throw rowsLimit }
        var cells = [[String]]()
        for (index, line) in lines.enumerated() {
            guard line.utf8.count <= 131_072,
                  let line = MarkdownTableParser.boundedImportLine(String(line), maxColumns: maxColumns) else {
                throw invalidMarkdown
            }
            if index == 1 {
                guard MarkdownTableParser.isDividerRow(line),
                      MarkdownTableParser.cellTexts(in: line).count == cells.first?.count else { throw invalidMarkdown }
            } else {
                guard !MarkdownTableParser.isDividerRow(line) else { throw invalidMarkdown }
                cells.append(MarkdownTableParser.cellTexts(in: line))
            }
        }
        guard lines.count >= 3 else { throw invalidMarkdown }
        return cells
    }

    /// A new, independent set of notes. Only a validated review can build
    /// this value. The file store also verifies it against the on-disk codec.
    struct Batch: Sendable {
        let list: ItemList
        let items: [Item]

        fileprivate init(list: ItemList, items: [Item]) {
            self.list = list
            self.items = items
        }
    }

    @concurrent func prepare(_ selection: Selection, position: Double) async throws -> Batch {
        let name = selection.name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, !name.contains(where: \.isNewline), name.utf8.count <= 256 else {
            throw Failure("Enter a short, single-line list name.")
        }
        guard headings.indices.contains(selection.title), selection.columns.count == headings.count else {
            throw Failure("Choose the column that contains item titles.")
        }

        let now = Date(timeIntervalSince1970: Date.now.timeIntervalSince1970.rounded(.down))
        let draft = ListEditDraft(name: name, icon: "tablecells", color: .blue, parentId: nil)
        var list = draft.makeList(existing: nil, now: now, nextPosition: position)
        var fields = [(column: Int, field: DatabaseField)]()
        var optionBytes = 0
        for column in headings.indices where column != selection.title {
            guard let kind = selection.columns[column] else { continue }
            let name = propertyName(at: column)
            guard kind != .multiSelect else {
                throw Failure("Keep \(name) as Text or use Select for a single choice.")
            }
            var field = DatabaseField(name: name, kind: kind)
            if kind == .select {
                var known = [String: String]()
                var count = 0
                var bytes = 0
                for row in rows where !row[column].isEmpty {
                    let label = row[column]
                    count += 1
                    let key = DatabaseSchema.normalized(label)
                    if let existing = known[key] {
                        guard existing == label else {
                            throw Failure("Some options in \(name) differ only by case, spaces or accents. Check the names or keep Text.")
                        }
                        continue
                    }
                    guard !key.isEmpty, label.utf8.count <= 128, !label.contains(where: \.isNewline),
                          label == label.trimmingCharacters(in: .whitespaces), known.count < 50 else {
                        throw Failure("Use up to 50 short, single-line options in \(name) without surrounding spaces, or keep Text.")
                    }
                    known[key] = label
                    bytes += label.utf8.count + 100
                    field.options.append(.init(name: label))
                }
                guard count > 0 else { throw Failure("There are no options in \(name). Keep Text or skip this column.") }
                // Each document carries its options so it can leave the list.
                optionBytes += count * bytes
                guard optionBytes <= 12 * 1024 * 1024 else {
                    throw Failure("This table would repeat too many options in each note. Keep more columns as Text.")
                }
            }
            fields.append((column, field))
        }

        list.databaseFields = fields.map(\.field)
        var view = DatabaseView()
        view.columns = ["title"] + list.databaseFields.map(\.key)
        view.newItemType = "note"
        list.databaseViews = [view]

        var items = [Item]()
        for (index, row) in rows.enumerated() {
            try Task.checkCancellation()
            let title = row[selection.title]
            guard !title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                throw Failure("Item \(index + 1) has no title in \(headings[selection.title]). Choose another column or fill in the title.")
            }
            var item = Item(type: .note, title: title, listId: list.id, createdAt: now, sortIndex: index)
            for (column, field) in fields where !row[column].isEmpty {
                let value = row[column]
                let raw: String?
                let hint: String
                switch field.kind {
                case .text:
                    raw = value
                    hint = "Check the text."
                case .number:
                    // Decimal stores up to 38 significant digits. Never round
                    // a long identifier into a different number.
                    let valid = value.utf8.count <= 40 && value.utf8.filter { (48...57).contains($0) }.count <= 38
                        && value.range(of: #"^-?(?:[0-9]+(?:\.[0-9]*)?|\.[0-9]+)\z"#, options: .regularExpression) != nil
                    raw = valid ? value : nil
                    hint = "Use a number like 1250.50 without currency symbols or separators."
                case .date:
                    raw = value.utf8.count == 10 && ISO8601.date(from: value).map(ISO8601.localDayString(from:)) == value ? value : nil
                    hint = "Use a date like 2027-01-30."
                case .url:
                    raw = value.contains(where: \.isWhitespace) ? nil : value
                    hint = "Use a full http or https link."
                case .checkbox:
                    raw = switch value.lowercased() {
                    case "yes", "true", "1": "true"
                    case "no", "false", "0": "false"
                    default: nil
                    }
                    hint = "Use Yes or No, True or False, or 1 or 0."
                case .select:
                    raw = field.options.first { $0.name == value }?.id.uuidString
                    hint = "Check the option name."
                case .multiSelect, nil:
                    raw = nil
                    hint = "Choose another format."
                }
                guard let raw, DatabaseSchema.set(raw, field: field, in: &item) else {
                    throw Failure("Check \(field.name) in item \(index + 1). \(hint) Choose Text to keep the original value.")
                }
            }
            items.append(item)
        }
        return .init(list: list, items: items)
    }
}
