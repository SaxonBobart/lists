import Foundation

/// The Notes screen projects the same items as the collection, including
/// nested notes. Search keeps the library's match ranking across all lists.
enum NotesOverview {
    typealias Sort = ListViewPreferences.SortMode

    static func groups(notes: [Item], lists: [ItemList], query: String, sort: Sort,
                       direction: ListViewPreferences.SortDirection,
                       now: Date = .now, calendar: Calendar = .current) -> [SmartListGroup] {
        if !query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            let matches = LibrarySearch.results(query: query, items: notes, lists: lists, files: [], filter: .items)
            return flat(matches.compactMap { result in
                guard case .item(let note) = result else { return nil }
                return note
            })
        }
        let sorted = notes.sortedBy(sort, direction: direction)
        guard sort == .created || sort == .modified else { return flat(sorted) }

        let start = calendar.startOfDay(for: now)
        let yesterday = calendar.date(byAdding: .day, value: -1, to: start) ?? start
        let week = calendar.date(byAdding: .day, value: -7, to: start) ?? yesterday
        let month = calendar.date(byAdding: .day, value: -30, to: start) ?? week
        let tomorrow = calendar.dateInterval(of: .day, for: now)?.end ?? .distantFuture
        let format = Date.FormatStyle(locale: calendar.locale ?? .autoupdatingCurrent, calendar: calendar,
                                      timeZone: calendar.timeZone).month(.wide).year()
        func heading(_ date: Date) -> String {
            if date >= tomorrow { return "Later" }
            if date >= start { return "Today" }
            if date >= yesterday { return "Yesterday" }
            if date >= week { return "Previous 7 Days" }
            if date >= month { return "Previous 30 Days" }
            return date.formatted(format)
        }

        var headings: [String] = []
        var rows: [[SmartListRow]] = []
        for note in sorted {
            let text = heading(sort == .created ? note.createdAt : note.modifiedAt)
            if headings.last != text {
                let id = "notes.heading.\(headings.count)"
                headings.append(text)
                rows.append([.sectionTitle(id: id, text: text, isOverdue: false)])
            }
            rows[rows.count - 1].append(.item(id: note.id, indent: 0))
        }
        return rows.enumerated().map { SmartListGroup(id: "notes.\($0.offset)", rows: $0.element) }
    }

    static func total(_ groups: [SmartListGroup]) -> Int {
        groups.reduce(into: 0) { count, group in
            for row in group.rows {
                if case .item = row { count += 1 }
            }
        }
    }

    private static func flat(_ items: [Item]) -> [SmartListGroup] {
        if items.isEmpty { return [] }
        return [SmartListGroup(id: "notes", rows: items.map { .item(id: $0.id, indent: 0) })]
    }

    /// Plain row labels are also spoken by VoiceOver. Keep them close to
    /// the visible excerpt and leave complete rows available to search.
    static func preview(_ item: Item, compact: Bool = false, lines: Int = 2) -> String {
        guard !item.body.isEmpty else { return "" }
        let prefix = item.body.prefix(4096)
        let shortened = prefix.endIndex != item.body.endIndex
        var source = String(prefix)
        // Avoid exposing the beginning of a long link destination.
        if shortened, let newline = source.lastIndex(where: \.isNewline),
           source[..<newline].contains(where: { !$0.isWhitespace }) {
            source.removeSubrange(source.index(after: newline)...)
        }
        if source.contains("|") {
            let originalLength = source.utf16.count
            let text = NSMutableString(string: source)
            for table in MarkdownTableParser.tables(in: source).reversed() {
                let truncated = shortened && NSMaxRange(table.fullRange) == originalLength
                let count = table.bodyRows.count
                let cells = table.header.cells.map(\.text).filter { !$0.isEmpty }
                var parts = ["Table"]
                if !truncated && count > 0 {
                    parts.append(count == 1 ? "1 row" : "\(count.formatted()) rows")
                }
                if !cells.isEmpty {
                    parts.append(cells.prefix(3).joined(separator: ", ") + (cells.count > 3 ? "…" : ""))
                }
                text.replaceCharacters(in: table.fullRange, with: parts.joined(separator: " · ") + "\n")
            }
            source = text as String
        }
        var preview = item
        preview.body = MarkdownMediaReference.listPreviewSource(in: source)
        let stripped = preview.plainTextBody
        if compact { return excerpt(title: item.title, plainText: stripped) }
        var result = [String]()
        for (index, raw) in stripped.split(whereSeparator: \.isNewline).enumerated() {
            let line = raw.trimmingCharacters(in: .whitespaces)
            if line.isEmpty || (index == 0 && item.type == .note && line == item.title) { continue }
            result.append(line)
            if result.count >= lines || fillsPreview(line, compact: false) { break }
        }
        let text = result.joined(separator: "\n")
        return text.count > 144 ? String(text.prefix(143)) + "…" : text
    }

    /// Once a complete sentence can stand alone, avoid appending a
    /// separator or a second paragraph that will usually be truncated.
    private static func fillsPreview(_ line: String, compact: Bool) -> Bool {
        let length = line.count
        if length >= 120 { return true }
        guard length >= (compact ? 36 : 56), let last = line.last else { return false }
        return ".!?…。！？".contains(last)
    }

    /// Search can match a later paragraph, a table row, a tag or a property.
    /// Keep the match near the start of the preview even in a long paragraph.
    static func matchedExcerpt(in note: Item, plainText: String, query: String, list: ItemList?) -> String? {
        let needle = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !needle.isEmpty, match(needle, in: note.title) == nil else { return nil }
        func snippet(_ line: String) -> String? {
            guard let range = match(needle, in: line) else { return nil }
            let start = line.index(range.lowerBound, offsetBy: -18, limitedBy: line.startIndex) ?? line.startIndex
            let text = line[start...].prefix(160).trimmingCharacters(in: .whitespacesAndNewlines)
            return start == line.startIndex ? text : "…" + text
        }
        if let range = match(needle, in: plainText) {
            let line = plainText[plainText.lineRange(for: range)].trimmingCharacters(in: .whitespacesAndNewlines)
            if line.first == "|", line.last == "|", line.utf8.count < 8192 {
                let cells = MarkdownTableParser.cellTexts(in: line).filter { !$0.isEmpty }
                if let row = snippet(cells.joined(separator: " · ")) { return row }
            }
            if let result = snippet(line) { return result }
        }
        if let tag = note.tags.first(where: { match(needle, in: $0) != nil }) { return snippet("#" + tag) }
        guard !note.customProperties.isEmpty else { return nil }
        let fields = Dictionary((list?.databaseFields ?? []).map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        for property in note.customProperties {
            let field = LibrarySearch.propertyText(property, fields: fields)
            if let result = snippet(field.name + " · " + field.value) ?? snippet(property.name) { return result }
        }
        return nil
    }

    static func match(_ query: String, in text: String) -> Range<String.Index>? {
        guard !query.isEmpty else { return nil }
        return text.range(of: query, options: [.caseInsensitive, .diacriticInsensitive], locale: Locale(identifier: "en_US_POSIX"))
    }

    /// A body-only note keeps its first line as the title. Skip that line
    /// once in a preview and give headings, list rows and tables a single
    /// line. This never changes the Markdown.
    static func excerpt(title: String, plainText: String) -> String {
        var parts: [String] = []
        for (index, raw) in plainText.prefix(768).split(maxSplits: 4, whereSeparator: \.isNewline).prefix(4).enumerated() {
            let line = raw.trimmingCharacters(in: .whitespaces)
            if line.isEmpty || (index == 0 && line == title) { continue }
            if line.first == "|", line.last == "|" {
                let cells = MarkdownTableParser.cellTexts(in: line).filter { !$0.isEmpty }
                if cells.count >= 2 {
                    parts.append(cells.prefix(5).joined(separator: " · "))
                    break
                }
            }
            parts.append(line)
            if parts.count == 3 || fillsPreview(line, compact: true) { break }
        }
        return String(parts.joined(separator: " · ").prefix(160))
    }
}
