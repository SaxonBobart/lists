import UIKit

enum MarkdownTableAlignment: Hashable, Sendable {
    case none
    case left
    case center
    case right

    init(dividerCell: String) {
        let trimmed = dividerCell.trimmingCharacters(in: .whitespaces)
        let starts = trimmed.hasPrefix(":")
        let ends = trimmed.hasSuffix(":")
        switch (starts, ends) {
        case (true, true): self = .center
        case (true, false): self = .left
        case (false, true): self = .right
        default: self = .none
        }
    }

    var dividerCell: String {
        switch self {
        case .none: return "---"
        case .left: return ":---"
        case .center: return ":---:"
        case .right: return "---:"
        }
    }

    var next: MarkdownTableAlignment {
        switch self {
        case .none: return .left
        case .left: return .center
        case .center: return .right
        case .right: return .none
        }
    }
}

struct MarkdownTableCell: Hashable, Sendable {
    let column: Int
    let segmentRange: NSRange
    let contentRange: NSRange
    let text: String
}

struct MarkdownTableRow: Hashable, Sendable {
    enum Role: Hashable, Sendable {
        case header
        case divider
        case body(Int)
    }

    let role: Role
    let lineRange: NSRange
    let cells: [MarkdownTableCell]
}

struct MarkdownTable: Hashable, Sendable {
    let fullRange: NSRange
    let header: MarkdownTableRow
    let divider: MarkdownTableRow
    let bodyRows: [MarkdownTableRow]
    let alignments: [MarkdownTableAlignment]

    var columnCount: Int {
        max(header.cells.count, alignments.count, bodyRows.map(\.cells.count).max() ?? 0)
    }

    var rows: [MarkdownTableRow] {
        [header, divider] + bodyRows
    }
}

enum MarkdownTableVisualMetrics {
    struct CellMeasurement: Equatable {
        let text: String
        let editorWidth: CGFloat
        let fontLineHeight: CGFloat
        let textHeight: CGFloat
        let caretBottom: CGFloat
        let requiredEditorHeight: CGFloat
    }

    static let handleHitSize: CGFloat = 44
    static let handleVisualSize: CGFloat = 20
    static let handleDotDiameter: CGFloat = 3.5
    static let handleEdgeOffset: CGFloat = 6
    static let selectionCapExtent: CGFloat = 24
    static let rowSelectionCapExtent: CGFloat = 16
    static let selectionStrokeWidth: CGFloat = 3
    static let selectionGripDiameter: CGFloat = 12
    static let topHandleHeight: CGFloat = 44
    static let spacingBeforeTable: CGFloat = 0
    static let cornerRadius: CGFloat = 0
    static let horizontalCellPadding: CGFloat = 4
    static let verticalCellPadding: CGFloat = 10
    static let editorBottomAllowance: CGFloat = 3

    static func preferredFont(for role: MarkdownTextRole) -> UIFont {
        let body = UIFont.preferredFont(forTextStyle: .body)
        return role == .tableHeader
            ? UIFont.systemFont(ofSize: body.pointSize, weight: .semibold)
            : body
    }

    static func rowHandleGlyphCenterX(gridMinX: CGFloat) -> CGFloat {
        gridMinX - (selectionCapExtent - selectionStrokeWidth) / 2
    }

    static func columnHandleGlyphCenterY(gridMinY: CGFloat) -> CGFloat {
        gridMinY - (selectionCapExtent - selectionStrokeWidth) / 2
    }

    /// Keep familiar two- and three-column layouts edge-to-edge. When
    /// squeezing every column into the page would turn words into stacks
    /// of letters, grow only the table and keep the document at page width.
    static func gridWidth(viewport: CGFloat, columns: Int, font: UIFont) -> CGFloat {
        let minimum = min(viewport, max(104, ceil(font.pointSize * 6)))
        return max(viewport, CGFloat(max(1, columns)) * minimum)
    }

    static func editorWidth(viewport: CGFloat, columns: Int, font: UIFont) -> CGFloat {
        let count = max(1, columns)
        return max(1, gridWidth(viewport: viewport, columns: count, font: font) / CGFloat(count)
                   - 2 * horizontalCellPadding)
    }

    static func gridHorizontalFrame(outerX: CGFloat,
                                    outerWidth: CGFloat,
                                    isEditing: Bool) -> CGRect {
        CGRect(x: outerX,
               y: 0,
               width: max(0, outerWidth),
               height: 0)
    }

    static func cellMeasurement(text: String,
                                font: UIFont,
                                editorWidth: CGFloat,
                                caretBottom: CGFloat = 0) -> CellMeasurement {
        let width = max(1, editorWidth)
        // TextKit's used rect does not include the empty trailing fragment
        // created by a final newline. A zero-width character forces that
        // fragment to participate in measurement without changing the cell.
        let measuredText = text.hasSuffix("\n") ? text + "\u{200B}" : text
        let storage = NSTextStorage(
            string: measuredText.isEmpty ? "\u{200B}" : measuredText,
            attributes: [.font: font]
        )
        let layoutManager = NSLayoutManager()
        let container = NSTextContainer(
            size: CGSize(width: width, height: .greatestFiniteMagnitude)
        )
        container.lineFragmentPadding = 0
        container.maximumNumberOfLines = 0
        container.lineBreakMode = .byWordWrapping
        layoutManager.addTextContainer(container)
        storage.addLayoutManager(layoutManager)
        layoutManager.ensureLayout(for: container)
        let glyphRange = layoutManager.glyphRange(for: container)
        var lineFragmentBottom: CGFloat = 0
        layoutManager.enumerateLineFragments(forGlyphRange: glyphRange) {
            lineRect, _, _, _, _ in
            lineFragmentBottom = max(lineFragmentBottom, lineRect.maxY)
        }
        // Line-fragment rectangles are stable between an empty trailing line
        // and that same line containing its first glyph. Glyph used-rects are
        // not, which caused the row to move by a pixel on the first character.
        let textBottom = max(font.lineHeight, lineFragmentBottom)
        let layoutBottom = caretBottom > textBottom + 1
            ? caretBottom
            : textBottom
        let required = ceil(
            layoutBottom + editorBottomAllowance
        )
        return CellMeasurement(
            text: text,
            editorWidth: width,
            fontLineHeight: font.lineHeight,
            textHeight: ceil(textBottom),
            caretBottom: caretBottom,
            requiredEditorHeight: required
        )
    }

    static func inlineCellMeasurement(
        text: String,
        textRole: MarkdownTextRole,
        editorWidth: CGFloat,
        caretBottom: CGFloat = 0
    ) -> CellMeasurement {
        let width = max(1, editorWidth)
        let storage = MarkdownStyler(scope: .inlineOnly, textRole: textRole)
        let layout = MarkdownLayoutManager()
        let container = NSTextContainer(
            size: CGSize(width: width, height: .greatestFiniteMagnitude)
        )
        container.lineFragmentPadding = 0
        container.maximumNumberOfLines = 0
        container.lineBreakMode = .byWordWrapping
        let layoutDelegate = MarkdownLayoutDelegate()
        layoutDelegate.styler = storage
        layout.delegate = layoutDelegate
        layout.addTextContainer(container)
        storage.addLayoutManager(layout)
        storage.glyphInvalidatable = layout
        storage.mode = .live
        storage.cursorRange = NSRange(location: NSNotFound, length: 0)

        // Keep an inactive trailing editable line in layout even though
        // TextKit normally omits the final empty fragment from usedRect.
        let measuredText = text.hasSuffix("\n") ? text + "\u{200B}" : text
        storage.replaceCharacters(
            in: NSRange(location: 0, length: 0),
            with: measuredText.isEmpty ? "\u{200B}" : measuredText
        )
        layout.ensureLayout(for: container)
        let glyphRange = layout.glyphRange(for: container)
        var lineFragmentBottom: CGFloat = 0
        layout.enumerateLineFragments(forGlyphRange: glyphRange) {
            lineRect, _, _, _, _ in
            lineFragmentBottom = max(lineFragmentBottom, lineRect.maxY)
        }
        let baseFont = preferredFont(for: textRole)
        let textBottom = max(baseFont.lineHeight, lineFragmentBottom)
        return CellMeasurement(
            text: text,
            editorWidth: width,
            fontLineHeight: baseFont.lineHeight,
            textHeight: ceil(textBottom),
            caretBottom: caretBottom,
            requiredEditorHeight: ceil(
                max(textBottom, caretBottom) + editorBottomAllowance
            )
        )
    }

    static func rowHeight(for font: UIFont, lineCount: Int = 1) -> CGFloat {
        let text = Array(repeating: "X", count: max(1, lineCount))
            .joined(separator: "\n")
        return rowHeight(
            for: cellMeasurement(
                text: text,
                font: font,
                editorWidth: .greatestFiniteMagnitude
            )
        )
    }

    static func rowHeight(for measurement: CellMeasurement) -> CGFloat {
        max(
            44,
            ceil(measurement.requiredEditorHeight + 2 * verticalCellPadding)
        )
    }

    static func caretHeight(for font: UIFont, rowHeight: CGFloat) -> CGFloat {
        min(max(18, ceil(font.lineHeight)), max(18, rowHeight - 10))
    }

    static func rowHeights(
        for table: MarkdownTable,
        font: UIFont,
        editorWidth: CGFloat = .greatestFiniteMagnitude,
        liveMeasurements: [MarkdownTableCellAddress: CellMeasurement] = [:]
    ) -> [CGFloat] {
        let headerFont = UIFont.systemFont(ofSize: font.pointSize, weight: .semibold)
        let compactHeight = max(
            rowHeight(for: cellMeasurement(text: "", font: font, editorWidth: editorWidth)),
            rowHeight(for: cellMeasurement(text: "", font: headerFont, editorWidth: editorWidth))
        )
        return ([table.header] + table.bodyRows).enumerated().map { rowIndex, row in
            let rowFont = rowIndex == 0
                ? headerFont
                : font
            let measurements = (0..<table.columnCount).map { column in
                let address = MarkdownTableCellAddress(row: rowIndex, column: column)
                let text = row.cells.first(where: { $0.column == column })?.text ?? ""
                if let live = liveMeasurements[address],
                   live.text == text,
                   abs(live.editorWidth - editorWidth) < 0.5,
                   abs(live.fontLineHeight - rowFont.lineHeight) < 0.5 {
                    return live
                }
                return inlineCellMeasurement(
                    text: text,
                    textRole: rowIndex == 0 ? .tableHeader : .body,
                    editorWidth: editorWidth
                )
            }
            return max(compactHeight, rowHeight(
                for: measurements.max {
                    $0.requiredEditorHeight < $1.requiredEditorHeight
                } ?? inlineCellMeasurement(
                    text: "",
                    textRole: rowIndex == 0 ? .tableHeader : .body,
                    editorWidth: editorWidth
                )
            ))
        }
    }

    static func blockHeight(for table: MarkdownTable,
                            font: UIFont,
                            editorWidth: CGFloat = .greatestFiniteMagnitude,
                            liveMeasurements: [MarkdownTableCellAddress: CellMeasurement] = [:]) -> CGFloat {
        rowHeights(
            for: table,
            font: font,
            editorWidth: editorWidth,
            liveMeasurements: liveMeasurements
        ).reduce(0, +)
    }
}

struct MarkdownTableCellAddress: Hashable, Sendable {
    /// Visible table row: `0` is the header row, `1...` are body rows.
    let row: Int
    let column: Int
}

enum MarkdownTableKeyboardNavigation {
    enum Direction: Hashable, Sendable {
        case previousColumn
        case nextColumn
        case previousRow
        case nextRow
    }

    static func adjacent(
        from address: MarkdownTableCellAddress,
        rowCount: Int,
        columnCount: Int,
        direction: Direction
    ) -> MarkdownTableCellAddress? {
        guard rowCount > 0, columnCount > 0 else { return nil }
        switch direction {
        case .previousColumn:
            guard address.column > 0 else { return nil }
            return MarkdownTableCellAddress(row: address.row, column: address.column - 1)
        case .nextColumn:
            guard address.column + 1 < columnCount else { return nil }
            return MarkdownTableCellAddress(row: address.row, column: address.column + 1)
        case .previousRow:
            guard address.row > 0 else { return nil }
            return MarkdownTableCellAddress(row: address.row - 1, column: address.column)
        case .nextRow:
            guard address.row + 1 < rowCount else { return nil }
            return MarkdownTableCellAddress(row: address.row + 1, column: address.column)
        }
    }
}

enum MarkdownTableAccessibility {
    static func cellLabel(row: Int, column: Int, header: String) -> String {
        let columnNumber = column + 1
        let trimmedHeader = header.trimmingCharacters(in: .whitespacesAndNewlines)
        if row == 0 {
            if trimmedHeader.isEmpty {
                return "Column \(columnNumber) header"
            }
            if trimmedHeader.caseInsensitiveCompare("Column \(columnNumber)") == .orderedSame {
                return "\(trimmedHeader) header"
            }
            return "\(trimmedHeader), column \(columnNumber) header"
        }
        let columnName = trimmedHeader.isEmpty
            ? "column \(columnNumber)"
            : "\(trimmedHeader) column"
        return "Row \(row), \(columnName)"
    }
}

enum MarkdownTableExport {
    static func csv(_ table: MarkdownTable) -> String {
        let count = max(1, table.columnCount)
        let rows = [table.header.cells.map(\.text)] + table.bodyRows.map { $0.cells.map(\.text) }
        return rows
            .map { row in
                row.padded(to: count).map(csvCell).joined(separator: ",")
            }
            .joined(separator: "\n")
    }

    private static func csvCell(_ text: String) -> String {
        guard text.contains(",") || text.contains("\"") || text.contains("\n") else {
            return text
        }
        return "\"\(text.replacingOccurrences(of: "\"", with: "\"\""))\""
    }
}

enum MarkdownFenceSyntax {
    struct Block {
        let fullRange: NSRange
        let contentRange: NSRange
        let info: String
        let isClosed: Bool
    }

    static func blocks(in source: String) -> [Block] {
        let ns = source as NSString
        var result: [Block] = []
        var open: (start: Int, content: Int, marker: Character, count: Int, info: String)?
        var cursor = 0
        while cursor < ns.length {
            let range = ns.lineRange(for: NSRange(location: cursor, length: 0))
            let line = MarkdownSyntax.lineContent(in: ns, range: range)
            if let candidate = marker(in: line) {
                if let active = open {
                    if candidate.marker == active.marker, candidate.count >= active.count,
                       candidate.suffix.trimmingCharacters(in: .whitespaces).isEmpty {
                        result.append(Block(
                            fullRange: NSRange(location: active.start, length: NSMaxRange(range) - active.start),
                            contentRange: NSRange(location: active.content, length: cursor - active.content),
                            info: active.info, isClosed: true))
                        open = nil
                    }
                } else if candidate.marker != "`" || !candidate.suffix.contains("`") {
                    open = (cursor, NSMaxRange(range), candidate.marker, candidate.count,
                            candidate.suffix.trimmingCharacters(in: .whitespaces))
                }
            }
            cursor = NSMaxRange(range)
        }
        if let active = open {
            result.append(Block(fullRange: NSRange(location: active.start, length: ns.length - active.start),
                                contentRange: NSRange(location: active.content, length: ns.length - active.content),
                                info: active.info, isClosed: false))
        }
        return result
    }

    static func marker(in line: String)
        -> (marker: Character, count: Int, suffix: String)? {
        let indentation = line.prefix { $0 == " " }.count
        guard indentation <= 3 else { return nil }
        let content = line.dropFirst(indentation)
        guard let marker = content.first, marker == "`" || marker == "~" else { return nil }
        let count = content.prefix { $0 == marker }.count
        guard count >= 3 else { return nil }
        return (marker, count, String(content.dropFirst(count)))
    }

}

enum MarkdownTableParser {
    static func tables(in source: String) -> [MarkdownTable] {
        let ns = source as NSString
        guard ns.length > 0 else { return [] }

        var tables: [MarkdownTable] = []
        var cursor = 0
        var openFence: (marker: Character, count: Int)?
        while cursor < ns.length {
            let headerRange = ns.lineRange(for: NSRange(location: cursor, length: 0))
            let headerLine = MarkdownSyntax.lineContent(in: ns, range: headerRange)
            // Code examples must never become interactive tables or table-command targets.
            if let fence = MarkdownFenceSyntax.marker(in: headerLine) {
                if let open = openFence {
                    if fence.marker == open.marker, fence.count >= open.count,
                       fence.suffix.trimmingCharacters(in: .whitespaces).isEmpty {
                        openFence = nil
                    }
                } else if fence.marker != "`" || !fence.suffix.contains("`") {
                    openFence = (fence.marker, fence.count)
                }
                cursor = NSMaxRange(headerRange)
                continue
            }
            if openFence != nil {
                cursor = NSMaxRange(headerRange)
                continue
            }
            guard let dividerRange = nextLineRange(after: headerRange, in: ns) else { break }
            let dividerLine = MarkdownSyntax.lineContent(in: ns, range: dividerRange)

            if isTableRow(headerLine), isDividerRow(dividerLine),
               cellTexts(in: headerLine).count == cellTexts(in: dividerLine).count {
                var rowRanges = [headerRange, dividerRange]
                var next = NSMaxRange(dividerRange)
                while next < ns.length {
                    let rowRange = ns.lineRange(for: NSRange(location: next, length: 0))
                    let rowLine = MarkdownSyntax.lineContent(in: ns, range: rowRange)
                    guard isTableRow(rowLine) else { break }
                    rowRanges.append(rowRange)
                    next = NSMaxRange(rowRange)
                }

                let header = MarkdownTableRow(
                    role: .header,
                    lineRange: headerRange,
                    cells: cells(in: headerLine, lineRange: headerRange)
                )
                let dividerCells = cells(in: dividerLine, lineRange: dividerRange)
                let divider = MarkdownTableRow(
                    role: .divider,
                    lineRange: dividerRange,
                    cells: dividerCells
                )
                let bodyRows = rowRanges.dropFirst(2).enumerated().map { offset, range in
                    MarkdownTableRow(
                        role: .body(offset),
                        lineRange: range,
                        cells: cells(in: MarkdownSyntax.lineContent(in: ns, range: range), lineRange: range)
                    )
                }
                let fullRange = NSRange(location: headerRange.location,
                                        length: NSMaxRange(rowRanges.last ?? dividerRange) - headerRange.location)
                tables.append(MarkdownTable(
                    fullRange: fullRange,
                    header: header,
                    divider: divider,
                    bodyRows: bodyRows,
                    alignments: dividerCells.map { MarkdownTableAlignment(dividerCell: $0.text) }
                ))
                cursor = NSMaxRange(rowRanges.last ?? dividerRange)
            } else {
                cursor = NSMaxRange(headerRange)
            }
        }

        return tables
    }

    static func table(containing selection: NSRange, in source: String) -> MarkdownTable? {
        let ns = source as NSString
        let selection = MarkdownSyntax.clamped(selection, length: ns.length)
        let probe = min(selection.location, max(0, ns.length - 1))
        return tables(in: source).first {
            probe >= $0.fullRange.location && probe < NSMaxRange($0.fullRange)
        }
    }

    static func row(containing selection: NSRange, in table: MarkdownTable) -> MarkdownTableRow? {
        let probe = selection.location
        return table.rows.first {
            probe >= $0.lineRange.location && probe < NSMaxRange($0.lineRange)
        }
    }

    static func address(for row: MarkdownTableRow,
                        cell: MarkdownTableCell,
                        in table: MarkdownTable) -> MarkdownTableCellAddress? {
        switch row.role {
        case .header:
            return MarkdownTableCellAddress(row: 0, column: cell.column)
        case .body(let index):
            return MarkdownTableCellAddress(row: index + 1, column: cell.column)
        case .divider:
            return nil
        }
    }

    static func cell(containing selection: NSRange, in table: MarkdownTable) -> MarkdownTableCell? {
        guard let row = row(containing: selection, in: table), row.role != .divider else {
            return nil
        }
        let probe = selection.location
        if let exact = row.cells.first(where: {
            probe >= $0.segmentRange.location && probe <= NSMaxRange($0.segmentRange)
        }) {
            return exact
        }
        return row.cells.min {
            abs($0.segmentRange.location - probe) < abs($1.segmentRange.location - probe)
        }
    }

    static func snappedSelection(_ selection: NSRange, in source: String) -> NSRange {
        guard selection.length == 0,
              let table = table(containing: selection, in: source) else {
            return selection
        }
        guard let row = row(containing: selection, in: table) else {
            return selection
        }

        if row.role == .divider {
            let fallback = table.bodyRows.first?.cells.first
                ?? table.header.cells.first
            return fallback.map { NSRange(location: $0.contentRange.location, length: 0) }
                ?? selection
        }

        let location = selection.location
        let cell = cell(containing: selection, in: table)
            ?? nearestCell(in: row, to: location)
        guard let cell else { return selection }

        let start = cell.contentRange.location
        let end = NSMaxRange(cell.contentRange)
        let snapped = min(max(location, start), end)
        return NSRange(location: snapped, length: 0)
    }

    static func table(strictlyContaining location: Int, in source: String) -> MarkdownTable? {
        tables(in: source).first {
            location > $0.fullRange.location && location < NSMaxRange($0.fullRange)
        }
    }

    static func table(intersecting range: NSRange, in source: String) -> MarkdownTable? {
        tables(in: source).first { table in
            if range.length == 0 {
                return range.location > table.fullRange.location
                    && range.location < NSMaxRange(table.fullRange)
            }
            return NSIntersectionRange(range, table.fullRange).length > 0
        }
    }

    static func expandedAtomicSelection(_ selection: NSRange, in source: String) -> NSRange {
        guard selection.length > 0 else { return selection }
        var lower = selection.location
        var upper = NSMaxRange(selection)
        for table in tables(in: source)
        where NSIntersectionRange(selection, table.fullRange).length > 0 {
            lower = min(lower, table.fullRange.location)
            upper = max(upper, NSMaxRange(table.fullRange))
        }
        return NSRange(location: lower, length: upper - lower)
    }

    /// A pasted table can omit the outer pipes. Normalize them before
    /// parsing so the first and last cells cannot disappear on import.
    static func boundedImportLine(_ line: String, maxColumns: Int) -> String? {
        let trimmed = line.trimmingCharacters(in: .whitespaces)
        let pipes = unescapedPipeLocations(in: trimmed)
        guard let first = pipes.first, let last = pipes.last, pipes.count <= maxColumns + 1 else { return nil }
        let leading = first == 0 ? "" : "| "
        let trailing = last == trimmed.utf16.count - 1 ? "" : " |"
        return leading + trimmed + trailing
    }

    static func isTableRow(_ line: String) -> Bool {
        unescapedPipeLocations(in: line).count >= 2
    }

    static func isDividerRow(_ line: String) -> Bool {
        guard isTableRow(line) else { return false }
        let cells = cellTexts(in: line)
        guard !cells.isEmpty else { return false }
        return cells.allSatisfy(isDividerCell)
    }

    static func cellTexts(in line: String) -> [String] {
        cells(in: line, lineRange: NSRange(location: 0, length: (line as NSString).length))
            .map(\.text)
    }

    static func cells(in line: String, lineRange: NSRange) -> [MarkdownTableCell] {
        let ns = line as NSString
        let pipes = unescapedPipeLocations(in: line)
        guard pipes.count >= 2 else { return [] }

        var cells: [MarkdownTableCell] = []
        for column in 0..<(pipes.count - 1) {
            let segmentStart = pipes[column] + 1
            let segmentEnd = pipes[column + 1]
            var contentStart = segmentStart
            var contentEnd = segmentEnd

            while contentStart < contentEnd, ns.character(at: contentStart) == 0x20 {
                contentStart += 1
            }
            while contentEnd > contentStart, ns.character(at: contentEnd - 1) == 0x20 {
                contentEnd -= 1
            }

            let contentRange = NSRange(location: lineRange.location + contentStart,
                                       length: max(0, contentEnd - contentStart))
            let text = contentEnd > contentStart
                ? unescapeCellText(ns.substring(with: NSRange(location: contentStart,
                                                              length: contentEnd - contentStart)))
                : ""
            cells.append(MarkdownTableCell(
                column: column,
                segmentRange: NSRange(location: lineRange.location + segmentStart,
                                      length: max(0, segmentEnd - segmentStart)),
                contentRange: contentRange,
                text: text
            ))
        }
        return cells
    }

    static func render(header: [String],
                       alignments: [MarkdownTableAlignment],
                       bodyRows: [[String]]) -> (source: String, cellRanges: [[NSRange]]) {
        let columnCount = max(1, header.count, alignments.count, bodyRows.map(\.count).max() ?? 0)
        let normalizedHeader = padded(header, count: columnCount)
        let normalizedAlignments = padded(alignments, count: columnCount, fill: .none)
        let normalizedBody = bodyRows.isEmpty
            ? [Array(repeating: "", count: columnCount)]
            : bodyRows.map { padded($0, count: columnCount) }

        var source = ""
        var ranges: [[NSRange]] = []

        appendRow(normalizedHeader, to: &source, ranges: &ranges)
        source += "| " + normalizedAlignments.map(\.dividerCell).joined(separator: " | ") + " |\n"
        for row in normalizedBody {
            appendRow(row, to: &source, ranges: &ranges)
        }
        return (source, ranges)
    }

    static func escapeCellText(_ text: String) -> String {
        var result = ""
        var slashCount = 0
        for character in text {
            if character == "|" {
                result += String(repeating: "\\", count: slashCount.isMultiple(of: 2) ? 1 : 2)
            }
            result += character == "\n" ? "<br>" : String(character)
            slashCount = character == "\\" ? slashCount + 1 : 0
        }
        return result
    }

    private static func appendRow(_ row: [String], to source: inout String, ranges: inout [[NSRange]]) {
        var rowRanges: [NSRange] = []
        source += "|"
        for cell in row {
            source += " "
            let escaped = escapeCellText(cell)
            let start = (source as NSString).length
            source += escaped
            rowRanges.append(NSRange(location: start, length: (escaped as NSString).length))
            source += " |"
        }
        source += "\n"
        ranges.append(rowRanges)
    }

    private static func isDividerCell(_ cell: String) -> Bool {
        let trimmed = cell.trimmingCharacters(in: .whitespaces)
        guard trimmed.count >= 3 else { return false }
        var body = trimmed
        if body.first == ":" { body.removeFirst() }
        if body.last == ":" { body.removeLast() }
        return body.count >= 3 && body.allSatisfy { $0 == "-" }
    }

    private static func unescapeCellText(_ text: String) -> String {
        text.replacingOccurrences(of: "\\|", with: "|")
            .replacingOccurrences(of: "<br />", with: "\n")
            .replacingOccurrences(of: "<br/>", with: "\n")
            .replacingOccurrences(of: "<br>", with: "\n")
    }

    private static func unescapedPipeLocations(in line: String) -> [Int] {
        let ns = line as NSString
        var locations: [Int] = []
        var backslashRun = 0
        for index in 0..<ns.length {
            let char = ns.character(at: index)
            if char == 0x5C {
                backslashRun += 1
                continue
            }
            if char == 0x7C, backslashRun.isMultiple(of: 2) {
                locations.append(index)
            }
            backslashRun = 0
        }
        return locations
    }

    private static func nextLineRange(after lineRange: NSRange, in ns: NSString) -> NSRange? {
        let start = NSMaxRange(lineRange)
        guard start < ns.length else { return nil }
        return ns.lineRange(for: NSRange(location: start, length: 0))
    }

    private static func nearestCell(in row: MarkdownTableRow, to location: Int) -> MarkdownTableCell? {
        row.cells.min {
            distance(from: location, to: $0.contentRange) < distance(from: location, to: $1.contentRange)
        }
    }

    private static func distance(from location: Int, to range: NSRange) -> Int {
        if location < range.location { return range.location - location }
        if location > NSMaxRange(range) { return location - NSMaxRange(range) }
        return 0
    }

    private static func padded(_ values: [String], count: Int) -> [String] {
        values + Array(repeating: "", count: max(0, count - values.count))
    }

    private static func padded(_ values: [MarkdownTableAlignment],
                               count: Int,
                               fill: MarkdownTableAlignment) -> [MarkdownTableAlignment] {
        values + Array(repeating: fill, count: max(0, count - values.count))
    }
}

enum MarkdownTableCommand: Hashable, Sendable {
    case addRowAbove
    case addRowBelow
    case addColumnBefore
    case addColumnAfter
    case deleteRow
    case deleteColumn
    case moveRowUp
    case moveRowDown
    case moveColumnLeft
    case moveColumnRight
    case cycleAlignment
    case setAlignment(MarkdownTableAlignment)
    case deleteTable

    func apply(to source: String,
               selection: NSRange,
               selectedRange: ClosedRange<Int>? = nil) -> (source: String, selection: NSRange) {
        guard let table = MarkdownTableParser.table(containing: selection, in: source) else {
            return (source, selection)
        }

        let column = MarkdownTableParser.cell(containing: selection, in: table)?.column ?? 0
        let selectedRow = MarkdownTableParser.row(containing: selection, in: table)
        let bodyRowIndex: Int? = {
            if case .body(let index) = selectedRow?.role { return index }
            return nil
        }()
        let selectedVisibleRow = (bodyRowIndex ?? -1) + 1

        var header = table.header.cells.map(\.text)
        var alignments = table.alignments
        var body = table.bodyRows.map { $0.cells.map(\.text) }
        let columnCount = max(1, table.columnCount)
        header = header.padded(to: columnCount)
        alignments = alignments.padded(to: columnCount, fill: .none)
        body = body.isEmpty ? [Array(repeating: "", count: columnCount)] : body.map { $0.padded(to: columnCount) }

        let rowRange = clampedRange(selectedRange ?? selectedVisibleRow...selectedVisibleRow,
                                    lower: 0,
                                    upper: body.count)
        let columnRange = clampedRange(selectedRange ?? column...column,
                                       lower: 0,
                                       upper: columnCount - 1)
        let targetRow: Int
        let targetColumn: Int

        switch self {
        case .addRowAbove:
            var rows = [header] + body
            let insertIndex = min(max(0, rowRange.lowerBound), rows.count)
            rows.insert(Array(repeating: "", count: columnCount), at: insertIndex)
            header = rows.removeFirst()
            body = rows
            targetRow = insertIndex
            targetColumn = min(column, columnCount - 1)
        case .addRowBelow:
            var rows = [header] + body
            let insertIndex = min(rowRange.upperBound + 1, rows.count)
            rows.insert(Array(repeating: "", count: columnCount), at: insertIndex)
            header = rows.removeFirst()
            body = rows
            targetRow = insertIndex
            targetColumn = min(column, columnCount - 1)
        case .addColumnBefore:
            let insertColumn = columnRange.lowerBound
            header.insert("", at: insertColumn)
            alignments.insert(.none, at: insertColumn)
            for index in body.indices {
                body[index].insert("", at: insertColumn)
            }
            targetRow = (bodyRowIndex ?? -1) + 1
            targetColumn = insertColumn
        case .addColumnAfter:
            let insertColumn = min(columnRange.upperBound + 1, columnCount)
            header.insert("", at: insertColumn)
            alignments.insert(.none, at: insertColumn)
            for index in body.indices {
                body[index].insert("", at: insertColumn)
            }
            targetRow = (bodyRowIndex ?? -1) + 1
            targetColumn = insertColumn
        case .deleteRow:
            var rows = [header] + body
            if rowRange.count >= rows.count {
                return delete(table: table, from: source)
            }
            rows.removeSubrange(rowRange)
            header = rows.removeFirst()
            body = rows.isEmpty ? [Array(repeating: "", count: columnCount)] : rows
            targetRow = min(rowRange.lowerBound, body.count)
            targetColumn = min(column, max(0, columnCount - 1))
        case .deleteColumn:
            if columnRange.count >= columnCount {
                return delete(table: table, from: source)
            }
            header.removeSubrange(columnRange)
            alignments.removeSubrange(columnRange)
            for index in body.indices {
                body[index].removeSubrange(columnRange)
            }
            targetRow = (bodyRowIndex ?? -1) + 1
            targetColumn = min(columnRange.lowerBound, header.count - 1)
        case .moveRowUp:
            guard rowRange.lowerBound > 0 else {
                return (source, selection)
            }
            var rows = [header] + body
            let moved = Array(rows[rowRange])
            rows.removeSubrange(rowRange)
            let destination = rowRange.lowerBound - 1
            rows.insert(contentsOf: moved, at: destination)
            header = rows.removeFirst()
            body = rows
            targetRow = destination
            targetColumn = min(column, columnCount - 1)
        case .moveRowDown:
            var rows = [header] + body
            guard rowRange.upperBound + 1 < rows.count else {
                return (source, selection)
            }
            let moved = Array(rows[rowRange])
            rows.removeSubrange(rowRange)
            let destination = rowRange.lowerBound + 1
            rows.insert(contentsOf: moved, at: destination)
            header = rows.removeFirst()
            body = rows
            targetRow = destination
            targetColumn = min(column, columnCount - 1)
        case .moveColumnLeft:
            guard columnRange.lowerBound > 0 else {
                return (source, selection)
            }
            let destination = columnRange.lowerBound - 1
            let movedHeader = Array(header[columnRange])
            let movedAlignments = Array(alignments[columnRange])
            header.removeSubrange(columnRange)
            alignments.removeSubrange(columnRange)
            header.insert(contentsOf: movedHeader, at: destination)
            alignments.insert(contentsOf: movedAlignments, at: destination)
            for index in body.indices {
                let moved = Array(body[index][columnRange])
                body[index].removeSubrange(columnRange)
                body[index].insert(contentsOf: moved, at: destination)
            }
            targetRow = (bodyRowIndex ?? -1) + 1
            targetColumn = destination
        case .moveColumnRight:
            guard columnRange.upperBound + 1 < columnCount else {
                return (source, selection)
            }
            let destination = columnRange.lowerBound + 1
            let movedHeader = Array(header[columnRange])
            let movedAlignments = Array(alignments[columnRange])
            header.removeSubrange(columnRange)
            alignments.removeSubrange(columnRange)
            header.insert(contentsOf: movedHeader, at: destination)
            alignments.insert(contentsOf: movedAlignments, at: destination)
            for index in body.indices {
                let moved = Array(body[index][columnRange])
                body[index].removeSubrange(columnRange)
                body[index].insert(contentsOf: moved, at: destination)
            }
            targetRow = (bodyRowIndex ?? -1) + 1
            targetColumn = destination
        case .cycleAlignment:
            for index in columnRange {
                alignments[index] = alignments[index].next
            }
            targetRow = (bodyRowIndex ?? -1) + 1
            targetColumn = columnRange.lowerBound
        case .setAlignment(let alignment):
            for index in columnRange {
                alignments[index] = alignment
            }
            targetRow = (bodyRowIndex ?? -1) + 1
            targetColumn = columnRange.lowerBound
        case .deleteTable:
            return delete(table: table, from: source)
        }

        return replace(table: table,
                       in: source,
                       header: header,
                       alignments: alignments,
                       body: body,
                       targetRow: max(0, targetRow),
                       targetColumn: max(0, targetColumn))
    }

    private func clampedRange(_ range: ClosedRange<Int>,
                              lower: Int,
                              upper: Int) -> ClosedRange<Int> {
        let start = min(max(lower, range.lowerBound), upper)
        let end = min(max(start, range.upperBound), upper)
        return start...end
    }

    private func delete(table: MarkdownTable, from source: String) -> (source: String, selection: NSRange) {
        let ns = source as NSString
        let replacement = ns.replacingCharacters(in: table.fullRange, with: "")
        return (replacement, NSRange(location: table.fullRange.location, length: 0))
    }

    private func replace(table: MarkdownTable,
                         in source: String,
                         header: [String],
                         alignments: [MarkdownTableAlignment],
                         body: [[String]],
                         targetRow: Int,
                         targetColumn: Int) -> (source: String, selection: NSRange) {
        let ns = source as NSString
        let rendered = MarkdownTableParser.render(header: header, alignments: alignments, bodyRows: body)
        let replacement = ns.replacingCharacters(in: table.fullRange, with: rendered.source)
        let row = min(targetRow, rendered.cellRanges.count - 1)
        let column = min(targetColumn, rendered.cellRanges[row].count - 1)
        let relative = rendered.cellRanges[row][column]
        return (
            replacement,
            NSRange(location: table.fullRange.location + relative.location, length: relative.length)
        )
    }
}

enum MarkdownTableCellEdit {
    static func apply(to source: String,
                      table: MarkdownTable,
                      address: MarkdownTableCellAddress,
                      text: String) -> (source: String, selection: NSRange) {
        let columnCount = max(1, table.columnCount)
        var header = table.header.cells.map(\.text).padded(to: columnCount)
        let alignments = table.alignments.padded(to: columnCount, fill: .none)
        var body = table.bodyRows.map { $0.cells.map(\.text).padded(to: columnCount) }
        if body.isEmpty {
            body = [Array(repeating: "", count: columnCount)]
        }

        let column = min(max(0, address.column), columnCount - 1)
        if address.row == 0 {
            header[column] = text
        } else {
            let bodyRow = min(max(0, address.row - 1), body.count - 1)
            body[bodyRow][column] = text
        }

        let ns = source as NSString
        let rendered = MarkdownTableParser.render(header: header,
                                                  alignments: alignments,
                                                  bodyRows: body)
        let replacement = ns.replacingCharacters(in: table.fullRange, with: rendered.source)
        let row = min(max(0, address.row), rendered.cellRanges.count - 1)
        let range = rendered.cellRanges[row][column]
        return (
            replacement,
            NSRange(location: table.fullRange.location + NSMaxRange(range), length: 0)
        )
    }
}

enum MarkdownTableReorderAxis: Hashable, Sendable {
    case row
    case column
}

enum MarkdownTableDragDirection {
    static func accepts(_ velocity: CGPoint, for axis: MarkdownTableReorderAxis) -> Bool {
        let primary = axis == .row ? abs(velocity.y) : abs(velocity.x)
        let cross = axis == .row ? abs(velocity.x) : abs(velocity.y)
        return primary > 0 && primary >= cross
    }
}

enum MarkdownTableAtomicEditing {
    static func snappedCaret(_ proposed: Int,
                             previous: Int,
                             in source: String) -> Int {
        guard let table = MarkdownTableParser.table(
            strictlyContaining: proposed,
            in: source
        ) else { return proposed }
        return proposed >= previous
            ? NSMaxRange(table.fullRange)
            : table.fullRange.location
    }

    static func replacementRange(_ proposed: NSRange,
                                 in source: String) -> NSRange {
        guard proposed.location != NSNotFound else { return proposed }
        if proposed.length > 0 {
            return MarkdownTableParser.expandedAtomicSelection(proposed, in: source)
        }
        return proposed
    }

    static func deletionRange(_ proposed: NSRange,
                              caret: Int,
                              in source: String) -> NSRange {
        let expanded = MarkdownTableParser.expandedAtomicSelection(proposed, in: source)
        if expanded != proposed { return expanded }
        for table in MarkdownTableParser.tables(in: source) {
            let start = table.fullRange.location
            let end = NSMaxRange(table.fullRange)
            if caret == end,
               proposed.length == 1,
               NSMaxRange(proposed) == end {
                return table.fullRange
            }
            if caret == start,
               proposed.length == 1,
               proposed.location == start {
                return table.fullRange
            }
        }
        return proposed
    }
}

enum MarkdownTableBlockSpacing {
    static func normalized(source: String,
                           selection: NSRange) -> (source: String, selection: NSRange) {
        let ns = source as NSString
        let tables = MarkdownTableParser.tables(in: source)
        var insertionLocations: [Int] = []

        for table in tables {
            let start = table.fullRange.location
            let end = NSMaxRange(table.fullRange)
            if start > 0 {
                let hasBlankBefore = start >= 2
                    && ns.character(at: start - 1) == 0x0A
                    && ns.character(at: start - 2) == 0x0A
                if !hasBlankBefore {
                    insertionLocations.append(start)
                }
            }
            if end < ns.length {
                let hasBlankAfter = ns.character(at: end) == 0x0A
                if !hasBlankAfter {
                    insertionLocations.append(end)
                }
            }
        }

        guard !insertionLocations.isEmpty else { return (source, selection) }
        var normalized = source as NSString
        var mappedSelection = selection
        for location in insertionLocations.sorted(by: >) {
            normalized = normalized.replacingCharacters(
                in: NSRange(location: location, length: 0),
                with: "\n"
            ) as NSString
            if location <= mappedSelection.location {
                mappedSelection.location += 1
            } else if location < NSMaxRange(mappedSelection) {
                mappedSelection.length += 1
            }
        }
        return (normalized as String, mappedSelection)
    }
}

enum MarkdownTableDragSelectionPolicy {
    static func resolve(axis: MarkdownTableReorderAxis,
                        selectedIndex: Int,
                        selectedAxis: MarkdownTableReorderAxis?,
                        selectedRange: ClosedRange<Int>?) -> (source: ClosedRange<Int>, preservesSelection: Bool) {
        let preservesSelection = selectedAxis == axis
            && selectedRange?.contains(selectedIndex) == true
        return (
            preservesSelection ? (selectedRange ?? selectedIndex...selectedIndex) : selectedIndex...selectedIndex,
            preservesSelection
        )
    }
}

enum MarkdownTableBandSelectionRange {
    static func resolved(anchor: Int, candidate: Int) -> ClosedRange<Int> {
        min(anchor, candidate)...max(anchor, candidate)
    }
}

enum MarkdownTableNeighborSnap {
    static func offset(for index: Int,
                       source: ClosedRange<Int>,
                       destination: Int,
                       sourceExtent: CGFloat) -> CGFloat {
        if destination < source.lowerBound,
           index >= destination,
           index < source.lowerBound {
            return sourceExtent
        }
        if destination > source.lowerBound,
           index > source.upperBound,
           index < destination + source.count {
            return -sourceExtent
        }
        return 0
    }
}

enum MarkdownTableSelectionGripCandidate {
    static func column(at x: CGFloat,
                       isStart: Bool,
                       gridMinX: CGFloat,
                       columnWidth: CGFloat,
                       columnCount: Int) -> Int {
        guard columnCount > 0 else { return 0 }
        let adjustment = isStart ? columnWidth / 2 : -columnWidth / 2
        let proposed = Int(floor((x - gridMinX + adjustment) / max(1, columnWidth)))
        return min(max(0, proposed), columnCount - 1)
    }

    static func row(at y: CGFloat,
                    isStart: Bool,
                    rowRects: [CGRect]) -> Int {
        guard !rowRects.isEmpty else { return 0 }
        return rowRects.indices.min { lhs, rhs in
            let lhsEdge = isStart ? rowRects[lhs].minY : rowRects[lhs].maxY
            let rhsEdge = isStart ? rowRects[rhs].minY : rowRects[rhs].maxY
            return abs(lhsEdge - y) < abs(rhsEdge - y)
        } ?? 0
    }
}

enum MarkdownTableReorder {
    static func apply(axis: MarkdownTableReorderAxis,
                      from sourceIndex: Int,
                      to destinationIndex: Int,
                      selectedAddress: MarkdownTableCellAddress,
                      table: MarkdownTable,
                      source: String) -> (source: String, selection: NSRange) {
        apply(
            axis: axis,
            range: sourceIndex...sourceIndex,
            to: destinationIndex,
            selectedAddress: selectedAddress,
            table: table,
            source: source
        )
    }

    static func apply(axis: MarkdownTableReorderAxis,
                      range sourceRange: ClosedRange<Int>,
                      to destinationIndex: Int,
                      selectedAddress: MarkdownTableCellAddress,
                      table: MarkdownTable,
                      source: String) -> (source: String, selection: NSRange) {
        let columnCount = max(1, table.columnCount)
        var header = table.header.cells.map(\.text).padded(to: columnCount)
        let alignments = table.alignments.padded(to: columnCount, fill: .none)
        var reorderedAlignments = alignments
        var body = table.bodyRows.map { $0.cells.map(\.text).padded(to: columnCount) }
        guard !body.isEmpty else { return (source, selection(for: selectedAddress, in: table)) }

        let targetAddress: MarkdownTableCellAddress
        switch axis {
        case .row:
            var rows = [header] + body
            let lower = max(0, sourceRange.lowerBound)
            let upper = min(rows.count - 1, sourceRange.upperBound)
            guard lower <= upper else {
                return (source, selection(for: selectedAddress, in: table))
            }
            let count = upper - lower + 1
            let destination = min(max(0, destinationIndex), rows.count - count)
            guard lower != destination else {
                return (source, selection(for: selectedAddress, in: table))
            }
            let moved = Array(rows[lower...upper])
            rows.removeSubrange(lower...upper)
            rows.insert(contentsOf: moved, at: destination)
            header = rows.removeFirst()
            body = rows
            let selectedOffset = min(max(0, selectedAddress.row - lower), count - 1)
            targetAddress = MarkdownTableCellAddress(
                row: destination + selectedOffset,
                column: min(selectedAddress.column, columnCount - 1)
            )
        case .column:
            let lower = max(0, sourceRange.lowerBound)
            let upper = min(columnCount - 1, sourceRange.upperBound)
            guard lower <= upper else {
                return (source, selection(for: selectedAddress, in: table))
            }
            let count = upper - lower + 1
            let destination = min(max(0, destinationIndex), columnCount - count)
            guard lower != destination else {
                return (source, selection(for: selectedAddress, in: table))
            }
            let columns = lower...upper
            let movedHeader = Array(header[columns])
            let movedAlignments = Array(reorderedAlignments[columns])
            header.removeSubrange(columns)
            reorderedAlignments.removeSubrange(columns)
            header.insert(contentsOf: movedHeader, at: destination)
            reorderedAlignments.insert(contentsOf: movedAlignments, at: destination)
            for index in body.indices {
                let movedCells = Array(body[index][columns])
                body[index].removeSubrange(columns)
                body[index].insert(contentsOf: movedCells, at: destination)
            }
            let selectedOffset = min(max(0, selectedAddress.column - lower), count - 1)
            targetAddress = MarkdownTableCellAddress(
                row: min(selectedAddress.row, body.count),
                column: destination + selectedOffset
            )
        }

        let rendered = MarkdownTableParser.render(
            header: header,
            alignments: reorderedAlignments,
            bodyRows: body
        )
        let replacement = (source as NSString).replacingCharacters(
            in: table.fullRange,
            with: rendered.source
        )
        let targetRange = rendered.cellRanges[targetAddress.row][targetAddress.column]
        return (
            replacement,
            NSRange(
                location: table.fullRange.location + targetRange.location,
                length: targetRange.length
            )
        )
    }

    private static func selection(for address: MarkdownTableCellAddress,
                                  in table: MarkdownTable) -> NSRange {
        let visibleRows = [table.header] + table.bodyRows
        guard let row = visibleRows[safe: address.row],
              let cell = row.cells.first(where: { $0.column == address.column }) else {
            return NSRange(location: table.fullRange.location, length: 0)
        }
        return cell.contentRange
    }
}

private struct MarkdownTableOverlayGeometry {
    let viewportWidth: CGFloat
    let frameRect: CGRect
    let gridRect: CGRect
    let rowRects: [CGRect]
    let rowHeights: [CGFloat]
    let columnCount: Int
}

/// Only the grid moves sideways. The parent text view keeps ownership of
/// document scrolling, selection and the table's single TextKit block.
private final class MarkdownTableViewport: UIScrollView {
    let overlay = MarkdownTableOverlayView()
    private var leadingInset: CGFloat = 0
    private let gripClearance = MarkdownTableVisualMetrics.selectionGripDiameter / 2 + 1

    init(index: Int) {
        super.init(frame: .zero)
        accessibilityIdentifier = "markdown.table.scroll.\(index)"
        overlay.accessibilityIdentifier = "markdown.table.\(index)"
        addSubview(overlay)
        isOpaque = false
        backgroundColor = .clear
        contentInsetAdjustmentBehavior = .never
        isDirectionalLockEnabled = true
        showsVerticalScrollIndicator = false
        delaysContentTouches = false
        scrollsToTop = false
        bounces = false
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func fit(_ geometry: MarkdownTableOverlayGeometry) {
        let width = geometry.viewportWidth
        let shouldScroll = geometry.frameRect.width > width + 0.5
        let offset = contentOffset.x
        leadingInset = geometry.gridRect.minX
        var frame = geometry.frameRect
        frame.size.width = width
        // The last column and row have grips centred on their outer
        // borders. Let their full diameter fit inside the clipping region.
        let clearance = shouldScroll ? gripClearance : 0
        frame.size.height += clearance
        let size = CGSize(width: geometry.frameRect.width + clearance, height: frame.height)
        if self.frame != frame { self.frame = frame }
        if contentSize != size { contentSize = size }
        if isScrollEnabled != shouldScroll { isScrollEnabled = shouldScroll }
        clipsToBounds = shouldScroll
        overlay.frame = CGRect(origin: .zero, size: geometry.frameRect.size)
        move(to: offset)
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        overlay.viewportDidScroll()
    }

    override func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
        if gestureRecognizer === panGestureRecognizer {
            let velocity = panGestureRecognizer.velocity(in: self)
            if abs(velocity.y) > abs(velocity.x) { return false }
        }
        return super.gestureRecognizerShouldBegin(gestureRecognizer)
    }

    override func point(inside point: CGPoint, with event: UIEvent?) -> Bool {
        if super.point(inside: point, with: event), overlay.bounds.contains(point) { return true }
        // Floating handles have a larger hit area than the rendered grid.
        // Offscreen cells must never intercept touches in the page margin.
        let local = overlay.convert(point, from: self)
        guard !overlay.bounds.contains(local) else { return false }
        return overlay.point(inside: local, with: event)
    }

    func revealColumn(containing editor: CGRect) {
        guard isScrollEnabled else { return }
        // Include the cell's inset so returning to column one also returns
        // the leading border to the edge of the page.
        let cell = editor.insetBy(dx: -MarkdownTableVisualMetrics.horizontalCellPadding, dy: 0)
        if cell.minX < bounds.minX + leadingInset {
            move(to: cell.minX - leadingInset)
        } else if cell.maxX + gripClearance > bounds.maxX {
            move(to: cell.maxX + gripClearance - bounds.width)
        }
    }

    private func move(to x: CGFloat) {
        let limit = max(0, contentSize.width - bounds.width)
        let point = CGPoint(x: min(limit, max(0, x)), y: 0)
        if contentOffset != point { setContentOffset(point, animated: false) }
    }
}

private struct MarkdownTableFieldPayload {
    let table: MarkdownTable
    let address: MarkdownTableCellAddress
}

private final class MarkdownTableCellTextView: ListsEditingTextView {
    var tablePayload: MarkdownTableFieldPayload?
    weak var tableController: MarkdownTableOverlayController?
    var isSynchronizingSource = false
    let markdownStorage: MarkdownStyler
    private let markdownLayoutDelegate: MarkdownLayoutDelegate
    let textRole: MarkdownTextRole

    init(textRole: MarkdownTextRole) {
        self.textRole = textRole
        let storage = MarkdownStyler(scope: .inlineOnly, textRole: textRole)
        let layout = MarkdownLayoutManager()
        let container = NSTextContainer(size: .zero)
        container.widthTracksTextView = true
        container.lineFragmentPadding = 0
        let layoutDelegate = MarkdownLayoutDelegate()
        layoutDelegate.styler = storage
        layout.delegate = layoutDelegate
        layout.addTextContainer(container)
        storage.addLayoutManager(layout)
        storage.glyphInvalidatable = layout
        markdownStorage = storage
        markdownLayoutDelegate = layoutDelegate
        super.init(frame: .zero, textContainer: container)
        updatePreferredFont()
        registerForTraitChanges([UITraitPreferredContentSizeCategory.self]) {
            (self: Self, _: UITraitCollection) in
            self.updatePreferredFont()
            self.markdownStorage.invalidateLayoutDependentStyling()
            self.tableController?.preferredContentSizeCategoryDidChange()
        }
        linkTextAttributes = [
            .foregroundColor: UIColor(ListsTokens.accent),
            .underlineStyle: NSUnderlineStyle.single.rawValue,
            .underlineColor: UIColor(ListsTokens.accent)
        ]
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override var canBecomeFirstResponder: Bool {
        true
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        preserveUnboundedTextHeight()
    }

    private func preserveUnboundedTextHeight() {
        // A non-scrolling UITextView reenables height tracking as its frame
        // changes. A self-sizing cell must lay out beyond its old height to
        // measure Return and wrapped text, rather than shrinking to the glyphs
        // that happened to fit before the edit. Width still tracks the cell.
        textContainer.heightTracksTextView = false
        if textContainer.size.height != .greatestFiniteMagnitude {
            textContainer.size.height = .greatestFiniteMagnitude
        }
    }

    func currentMeasurement() -> MarkdownTableVisualMetrics.CellMeasurement {
        preserveUnboundedTextHeight()
        layoutManager.ensureLayout(for: textContainer)
        let glyphRange = layoutManager.glyphRange(for: textContainer)
        var lineFragmentBottom: CGFloat = 0
        layoutManager.enumerateLineFragments(forGlyphRange: glyphRange) {
            lineRect, _, _, _, _ in
            lineFragmentBottom = max(lineFragmentBottom, lineRect.maxY)
        }
        let baseFont = MarkdownTableVisualMetrics.preferredFont(for: textRole)
        let caretBottom: CGFloat
        if isFirstResponder, let end = selectedTextRange?.end {
            caretBottom = caretRect(for: end).maxY
        } else {
            caretBottom = 0
        }
        // Return creates a real insertion line with no glyphs. The live
        // measurement overrides the serialized cell's measurement, so it
        // must include TextKit's extra fragment before the caret callback
        // arrives; otherwise the newly inserted line stays below the cell.
        let trailingLineBottom: CGFloat
        if (text ?? "").hasSuffix("\n") {
            trailingLineBottom = max(layoutManager.extraLineFragmentRect.maxY,
                                     lineFragmentBottom + baseFont.lineHeight)
        } else {
            trailingLineBottom = 0
        }
        let textBottom = max(baseFont.lineHeight, lineFragmentBottom, trailingLineBottom)
        return MarkdownTableVisualMetrics.CellMeasurement(
            text: text ?? "",
            editorWidth: max(1, bounds.width),
            fontLineHeight: baseFont.lineHeight,
            textHeight: ceil(textBottom),
            caretBottom: caretBottom,
            requiredEditorHeight: ceil(
                max(textBottom, caretBottom)
                    + MarkdownTableVisualMetrics.editorBottomAllowance
            )
        )
    }

    override var keyCommands: [UIKeyCommand]? {
        let commands = [
            UIKeyCommand(input: "\t", modifierFlags: [], action: #selector(handleTab)),
            UIKeyCommand(input: "\t", modifierFlags: [.shift], action: #selector(handleShiftTab)),
            UIKeyCommand(
                input: UIKeyCommand.inputLeftArrow,
                modifierFlags: [.control],
                action: #selector(handlePreviousColumn)
            ),
            UIKeyCommand(
                input: UIKeyCommand.inputRightArrow,
                modifierFlags: [.control],
                action: #selector(handleNextColumn)
            ),
            UIKeyCommand(
                input: UIKeyCommand.inputUpArrow,
                modifierFlags: [.control],
                action: #selector(handlePreviousRow)
            ),
            UIKeyCommand(
                input: UIKeyCommand.inputDownArrow,
                modifierFlags: [.control],
                action: #selector(handleNextRow)
            ),
            UIKeyCommand(
                input: "k",
                modifierFlags: [.command],
                action: #selector(handleLinkCommand)
            )
        ]
        // A cell uses Tab for table navigation. Otherwise focus traversal
        // can consume the keystroke before these responder commands run.
        commands[0].wantsPriorityOverSystemBehavior = true
        commands[1].wantsPriorityOverSystemBehavior = true
        commands[2].discoverabilityTitle = "Previous Table Column"
        commands[3].discoverabilityTitle = "Next Table Column"
        commands[4].discoverabilityTitle = "Previous Table Row"
        commands[5].discoverabilityTitle = "Next Table Row"
        commands[6].discoverabilityTitle = "Add Link"
        // UIKit normally sends these shortcuts to this cell's private text
        // history. The Markdown document owns both text and structural edits.
        let undo = UIKeyCommand(input: "z", modifierFlags: .command, action: #selector(undoInDocument))
        let redo = UIKeyCommand(input: "z", modifierFlags: [.command, .shift], action: #selector(redoInDocument))
        undo.discoverabilityTitle = "Undo"
        redo.discoverabilityTitle = "Redo"
        undo.wantsPriorityOverSystemBehavior = true
        redo.wantsPriorityOverSystemBehavior = true
        return commands + [undo, redo]
    }

    override func canPerformAction(_ action: Selector, withSender sender: Any?) -> Bool {
        if action == #selector(handleTab) || action == #selector(handleShiftTab) {
            return markedTextRange == nil && tableController != nil
        }
        if action == #selector(undoInDocument) || action == #selector(redoInDocument) {
            guard markedTextRange == nil, let history = tableController?.documentHistory else { return false }
            return action == #selector(undoInDocument) ? history.canUndo : history.canRedo
        }
        return super.canPerformAction(action, withSender: sender)
    }

    @objc private func undoInDocument() {
        guard markedTextRange == nil else { return }
        tableController?.undoInDocument()
    }

    @objc private func redoInDocument() {
        guard markedTextRange == nil else { return }
        tableController?.redoInDocument()
    }

    @objc private func handleTab() {
        tableController?.move(from: self, backward: false)
    }

    @objc private func handleShiftTab() {
        tableController?.move(from: self, backward: true)
    }

    @objc private func handlePreviousColumn() {
        tableController?.move(from: self, direction: .previousColumn)
    }

    @objc private func handleNextColumn() {
        tableController?.move(from: self, direction: .nextColumn)
    }

    @objc private func handlePreviousRow() {
        tableController?.move(from: self, direction: .previousRow)
    }

    @objc private func handleNextRow() {
        tableController?.move(from: self, direction: .nextRow)
    }

    @objc private func handleLinkCommand() {
        tableController?.requestDocumentLink()
    }

    private func updatePreferredFont() {
        font = MarkdownTableVisualMetrics.preferredFont(for: textRole)
    }
}

@MainActor
final class MarkdownTableOverlayController: NSObject,
                                            UITextViewDelegate,
                                            UIGestureRecognizerDelegate {
    private weak var textView: MarkdownInternalTextView?
    private weak var coordinator: EditorCoordinator?
    private var tableViews: [Int: MarkdownTableOverlayView] = [:]
    private var liveCellMeasurements:
        [Int: [MarkdownTableCellAddress: MarkdownTableVisualMetrics.CellMeasurement]] {
        get { (textView?.textStorage as? MarkdownStyler)?.tableCellMeasurements ?? [:] }
        set { (textView?.textStorage as? MarkdownStyler)?.tableCellMeasurements = newValue }
    }
    private var isApplyingCellEdit = false
    private var isRefreshing = false
    private lazy var outsideTableTapRecognizer = UITapGestureRecognizer(
        target: self,
        action: #selector(handleOutsideTableTap(_:))
    )

    fileprivate var documentHistory: UndoManager? { textView?.undoManager }
    fileprivate func undoInDocument() { coordinator?.handleToolbarUndo() }
    fileprivate func redoInDocument() { coordinator?.handleToolbarRedo() }

    var hasActiveTableInteraction: Bool {
        tableViews.values.contains(where: \.hasActiveInteraction)
    }

    init(textView: MarkdownInternalTextView, coordinator: EditorCoordinator) {
        self.textView = textView
        self.coordinator = coordinator
        super.init()
    }

    func isAttached(to textView: MarkdownInternalTextView) -> Bool {
        self.textView === textView
    }

    func detach() {
        outsideTableTapRecognizer.view?.removeGestureRecognizer(
            outsideTableTapRecognizer
        )
        removeAll()
    }

    static func removeStaleOverlays(from textView: MarkdownInternalTextView) {
        for viewport in textView.subviews.compactMap({ $0 as? MarkdownTableViewport }) {
            viewport.overlay.uninstall()
        }
    }

    func refresh() {
        guard !isApplyingCellEdit, !isRefreshing else {
            return
        }
        isRefreshing = true
        defer { isRefreshing = false }
        guard let textView,
              let storage = textView.textStorage as? MarkdownStyler,
              storage.mode == .live else {
            removeAll()
            return
        }
        installOutsideTableTapRecognizer(in: textView)

        let tables = MarkdownTableParser.tables(in: storage.string)
        var activeKeys = Set<Int>()
        var measurementChanged = false
        for (index, table) in tables.enumerated() {
            let existingOverlay = tableViews[index]
            let isEditing = existingOverlay?.isEditing ?? false
            guard let geometry = geometry(for: table,
                                          in: textView,
                                          isEditing: isEditing) else { continue }
            activeKeys.insert(index)
            let overlay = existingOverlay ?? makeOverlay(index: index, in: textView)
            guard let viewport = overlay.superview as? MarkdownTableViewport else { continue }
            let resized = viewport.bounds.width != geometry.viewportWidth
            viewport.fit(geometry)
            overlay.configure(table: table,
                              geometry: geometry,
                              textView: textView,
                              target: self)
            overlay.layoutIfNeeded()
            if let field = overlay.activeCellEditor() {
                if resized { viewport.revealColumn(containing: field.frame) }
                measurementChanged = updateMeasurement(for: field) || measurementChanged
            }
            textView.bringSubviewToFront(viewport)
        }

        for (key, view) in tableViews where !activeKeys.contains(key) {
            view.uninstall()
            tableViews[key] = nil
        }
        if measurementChanged {
            DispatchQueue.main.async { [weak self] in self?.refresh() }
        }
    }

    private func makeOverlay(index: Int, in textView: MarkdownInternalTextView) -> MarkdownTableOverlayView {
        let viewport = MarkdownTableViewport(index: index)
        textView.addSubview(viewport)
        let overlay = viewport.overlay
        tableViews[index] = overlay
        return overlay
    }

    private func removeAll() {
        tableViews.values.forEach { $0.uninstall() }
        tableViews.removeAll()
        bandSelectionStateDidChange()
    }

    private func geometry(for table: MarkdownTable,
                          in textView: MarkdownInternalTextView,
                          isEditing: Bool) -> MarkdownTableOverlayGeometry? {
        let layout = textView.layoutManager
        let container = textView.textContainer
        layout.ensureLayout(for: container)

        let visibleRows = [table.header] + table.bodyRows
        let headerGlyphs = layout.glyphRange(
            forCharacterRange: table.header.lineRange,
            actualCharacterRange: nil
        )
        guard headerGlyphs.length > 0 else { return nil }
        var headerLineRect: CGRect?
        layout.enumerateLineFragments(forGlyphRange: headerGlyphs) {
            lineRect, _, _, _, stop in
            headerLineRect = lineRect.offsetBy(
                dx: textView.textContainerInset.left,
                dy: textView.textContainerInset.top
            )
            stop.pointee = true
        }
        guard let headerLineRect else { return nil }
        let font = textView.textStorage.attribute(
            .font,
            at: table.header.lineRange.location,
            effectiveRange: nil
        ) as? UIFont ?? UIFont.preferredFont(forTextStyle: .body)
        let pad = container.lineFragmentPadding
        let outerX = textView.textContainerInset.left + pad
        let outerWidth = max(0, container.size.width - 2 * pad)
        // Editing never changes table width. Handles float immediately beyond
        // the table edges, matching Apple Notes instead of creating a gutter.
        let horizontal = MarkdownTableVisualMetrics.gridHorizontalFrame(
            outerX: outerX,
            outerWidth: outerWidth,
            isEditing: isEditing
        )
        let x = horizontal.minX
        guard horizontal.width > 40 else { return nil }
        let width = MarkdownTableVisualMetrics.gridWidth(
            viewport: horizontal.width, columns: table.columnCount, font: font
        )
        let editorWidth = MarkdownTableVisualMetrics.editorWidth(
            viewport: horizontal.width, columns: table.columnCount, font: font
        )
        let rowHeights = MarkdownTableVisualMetrics.rowHeights(
            for: table,
            font: font,
            editorWidth: editorWidth,
            liveMeasurements: liveCellMeasurements[table.fullRange.location] ?? [:]
        )
        let blockHeight = rowHeights.reduce(0, +)
        let gridTop = headerLineRect.maxY - blockHeight
        var nextRowY = gridTop
        let rowData = zip(visibleRows, rowHeights).map {
            row, height -> (rect: CGRect, height: CGFloat) in
            defer { nextRowY += height }
            return (
                CGRect(
                    x: headerLineRect.minX,
                    y: nextRowY,
                    width: headerLineRect.width,
                    height: height
                ),
                height
            )
        }

        guard rowData.count == visibleRows.count,
              let first = rowData.first?.rect,
              let last = rowData.last?.rect else { return nil }

        let gridScreenRect = CGRect(x: x,
                                    y: first.minY,
                                    width: width,
                                    height: last.maxY - first.minY)
        // The overlay always includes the screen-edge handle lane. Keeping
        // this origin stable prevents the row handle from jumping inside the
        // first cell when editing state changes between layout passes.
        let frameX: CGFloat = 0
        let frameY = max(
            0,
            isEditing
                ? gridScreenRect.minY - MarkdownTableVisualMetrics.topHandleHeight
                : gridScreenRect.minY
        )
        let frameRect = CGRect(x: frameX,
                               y: frameY,
                               width: gridScreenRect.maxX - frameX,
                               height: gridScreenRect.maxY - frameY)
        let gridRect = CGRect(x: gridScreenRect.minX - frameRect.minX,
                              y: gridScreenRect.minY - frameRect.minY,
                              width: gridScreenRect.width,
                              height: gridScreenRect.height)
        let localRows = rowData.map {
            CGRect(x: gridRect.minX,
                   y: $0.rect.minY - frameRect.minY,
                   width: gridRect.width,
                   height: $0.rect.height)
        }
        return MarkdownTableOverlayGeometry(viewportWidth: horizontal.maxX,
                                            frameRect: frameRect,
                                            gridRect: gridRect,
                                            rowRects: localRows,
                                            rowHeights: rowData.map(\.height),
                                            columnCount: table.columnCount)
    }

    func textViewDidBeginEditing(_ textView: UITextView) {
        MarkdownProseAssistance.update(textView)
        guard let field = textView as? MarkdownTableCellTextView,
              let payload = field.tablePayload else { return }
        field.markdownStorage.cursorRange = field.selectedRange
        updateMeasurement(for: field)
        (field.editingBar as? MarkdownReminderToolbar)?
            .setEditingTableCell(true)
        tableViews.values.forEach { $0.deactivateTableSelection() }
        tableViews.values
            .first(where: { $0.represents(payload.table) })?
            .activateCell(payload.address)
        select(payload.table, address: payload.address)
        reveal(field)
        coordinator?.tableCellFormattingDidChange()
        coordinator?.copySelectionDidChange()
        DispatchQueue.main.async { [weak self] in
            self?.refresh()
        }
    }

    func textViewDidEndEditing(_ textView: UITextView) {
        guard let field = textView as? MarkdownTableCellTextView else { return }
        coordinator?.endTableTyping()
        field.markdownStorage.cursorRange = NSRange(location: NSNotFound, length: 0)
        if let payload = field.tablePayload {
            liveCellMeasurements[payload.table.fullRange.location]?[payload.address] = nil
            self.textView?.invalidateIntrinsicContentSize()
        }
        (field.editingBar as? MarkdownReminderToolbar)?
            .setEditingTableCell(false)
        coordinator?.tableCellFormattingDidChange()
        coordinator?.copySelectionDidChange()
        DispatchQueue.main.async { [weak self] in
            self?.refresh()
            self?.clearInactiveBandSelections()
        }
    }

    func textViewDidChangeSelection(_ textView: UITextView) {
        guard textView.markedTextRange == nil else { return }
        MarkdownProseAssistance.update(textView)
        guard let field = textView as? MarkdownTableCellTextView,
              !field.isSynchronizingSource,
              let payload = field.tablePayload else { return }
        field.markdownStorage.cursorRange = field.selectedRange
        updateMeasurement(for: field)
        tableViews.values
            .first(where: { $0.represents(payload.table) })?
            .activateCell(payload.address)
        coordinator?.tableCellFormattingDidChange()
        coordinator?.copySelectionDidChange()
        DispatchQueue.main.async { [weak self, weak field] in
            self?.refresh()
            if let field { self?.reveal(field) }
        }
    }

    @discardableResult
    private func updateMeasurement(for field: MarkdownTableCellTextView) -> Bool {
        guard field.bounds.width > 1, let payload = field.tablePayload else { return false }
        let measurement = field.currentMeasurement()
        guard liveCellMeasurements[payload.table.fullRange.location]?[payload.address] != measurement else { return false }
        liveCellMeasurements[payload.table.fullRange.location, default: [:]][payload.address] = measurement
        textView?.invalidateIntrinsicContentSize()
        textView?.setNeedsLayout()
        return true
    }

    func clearInactiveBandSelections() {
        tableViews.values.forEach { $0.clearBandSelectionIfInactive() }
    }

    func deactivateTableSelections() {
        tableViews.values.forEach { $0.deactivateTableSelection() }
        bandSelectionStateDidChange()
        refresh()
    }

    func containsTable(at point: CGPoint) -> Bool {
        tableViews.values.contains { $0.containsGridPoint(point, in: textView) }
    }

    private func installOutsideTableTapRecognizer(
        in textView: MarkdownInternalTextView
    ) {
        let interactionView: UIView = textView.enclosingDocumentScrollView
            ?? textView.superview
            ?? textView
        guard outsideTableTapRecognizer.view !== interactionView else { return }
        outsideTableTapRecognizer.view?.removeGestureRecognizer(
            outsideTableTapRecognizer
        )
        outsideTableTapRecognizer.name = "markdown.table.exit"
        outsideTableTapRecognizer.cancelsTouchesInView = false
        outsideTableTapRecognizer.delegate = self
        interactionView.addGestureRecognizer(outsideTableTapRecognizer)
    }

    @objc private func handleOutsideTableTap(
        _ recognizer: UITapGestureRecognizer
    ) {
        guard recognizer.state == .ended,
              let textView else { return }
        let location = recognizer.location(in: textView)
        let caretOffset = textView.closestPosition(to: location).map {
            textView.offset(from: textView.beginningOfDocument, to: $0)
        }
        tableViews.values.forEach { $0.resignCellEditors() }
        deactivateTableSelections()
        guard textView.bounds.contains(location) else { return }
        DispatchQueue.main.async { [weak textView] in
            guard let textView else { return }
            textView.isEditable = true
            textView.isSelectable = true
            textView.isUserInteractionEnabled = true
            textView.becomeFirstResponder()
            if let caretOffset {
                textView.selectedRange = NSRange(
                    location: min(max(0, caretOffset), textView.textStorage.length),
                    length: 0
                )
            }
            textView.setNeedsDisplay()
        }
    }

    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer,
                           shouldReceive touch: UITouch) -> Bool {
        guard gestureRecognizer === outsideTableTapRecognizer,
              tableViews.values.contains(where: \.hasActiveInteraction),
              let textView else { return false }
        return !containsTable(at: touch.location(in: textView))
    }

    func gestureRecognizer(
        _ gestureRecognizer: UIGestureRecognizer,
        shouldRecognizeSimultaneouslyWith otherGestureRecognizer: UIGestureRecognizer
    ) -> Bool {
        gestureRecognizer === outsideTableTapRecognizer
            || otherGestureRecognizer === outsideTableTapRecognizer
    }

    func bandSelectionStateDidChange() {
        coordinator?.tableBandSelectionDidChange(
            tableViews.values.contains(where: \.hasBandSelection)
        )
    }

    func textView(_ textView: UITextView,
                  shouldChangeTextIn range: NSRange,
                  replacementText string: String) -> Bool {
        guard let field = textView as? MarkdownTableCellTextView else { return true }
        if string == "\t" {
            move(from: field, backward: false)
            return false
        }
        return true
    }

    func textView(
        _ textView: UITextView,
        primaryActionFor textItem: UITextItem,
        defaultAction: UIAction
    ) -> UIAction? {
        guard textView is MarkdownTableCellTextView,
              case .link = textItem.content else {
            return defaultAction
        }
        return coordinator?.textView(textView, primaryActionFor: textItem, defaultAction: defaultAction) ?? defaultAction
    }

    func textView(
        _ textView: UITextView,
        menuConfigurationFor textItem: UITextItem,
        defaultMenu: UIMenu
    ) -> UITextItem.MenuConfiguration? {
        guard textView is MarkdownTableCellTextView,
              case .link = textItem.content else {
            return .init(menu: defaultMenu)
        }
        return nil
    }

    func textView(_ textView: UITextView, editMenuForTextInRanges ranges: [NSValue], suggestedActions: [UIMenuElement]) -> UIMenu? {
        coordinator?.textView(textView, editMenuForTextInRanges: ranges, suggestedActions: suggestedActions)
    }

    func textViewDidChange(_ textView: UITextView) {
        cellTextDidChange(textView)
    }

    func cellTextDidChange(_ textView: UITextView) {
        guard textView.markedTextRange == nil else { return }
        guard let field = textView as? MarkdownTableCellTextView,
              !field.isSynchronizingSource,
              let payload = field.tablePayload,
              let hostTextView = self.textView,
              let storage = hostTextView.textStorage as? MarkdownStyler,
              let table = MarkdownTableParser.tables(in: storage.string).first(where: {
                  $0.fullRange.location == payload.table.fullRange.location
              }) else { return }
        liveCellMeasurements[table.fullRange.location, default: [:]][payload.address] =
            field.currentMeasurement()
        isApplyingCellEdit = true
        let result = MarkdownTableCellEdit.apply(to: storage.string,
                                                 table: table,
                                                 address: payload.address,
                                                 text: field.text ?? "")
        coordinator?.applyExternalTableEdit(result, keepFirstResponder: field)
        isApplyingCellEdit = false
        coordinator?.tableCellFormattingDidChange()
        refresh()
        reveal(field)
    }

    func perform(_ command: MarkdownTableCommand,
                 table: MarkdownTable,
                 address: MarkdownTableCellAddress,
                 selectedRange: ClosedRange<Int>? = nil) {
        guard let textView,
              let storage = textView.textStorage as? MarkdownStyler else { return }
        let result = command.apply(to: storage.string,
                                   selection: selection(for: address, in: table),
                                   selectedRange: selectedRange)
        let target = targetCell(for: result.selection, in: result.source)
        // Opening a row/column menu resigns its cell. Remember its address
        // even though it no longer owns the keyboard at command time.
        let origin = tableViews.values.first { $0.represents(table) }?.commandOrigin(at: address)
        coordinator?.applyExternalTableEdit(result, keepFirstResponder: nil, commandOrigin: origin)
        if let target {
            DispatchQueue.main.async { [weak self] in
                guard let self, self.textView?.textStorage.string == result.source else { return }
                self.refresh()
                _ = self.tableViews.values
                    .first(where: { $0.represents(target.table) })?
                    .focusCell(target.address)
            }
        }
    }

    func reorder(_ axis: MarkdownTableReorderAxis,
                 table: MarkdownTable,
                 address: MarkdownTableCellAddress,
                 destinationIndex: Int) {
        let sourceIndex = axis == .row ? address.row : address.column
        reorder(
            axis,
            range: sourceIndex...sourceIndex,
            table: table,
            address: address,
            destinationIndex: destinationIndex
        )
    }

    func reorder(_ axis: MarkdownTableReorderAxis,
                 range: ClosedRange<Int>,
                 table: MarkdownTable,
                 address: MarkdownTableCellAddress,
                 destinationIndex: Int,
                 selectedRangeAfterReorder: ClosedRange<Int>? = nil) {
        guard let textView,
              let storage = textView.textStorage as? MarkdownStyler else { return }
        let result = MarkdownTableReorder.apply(
            axis: axis,
            range: range,
            to: destinationIndex,
            selectedAddress: address,
            table: table,
            source: storage.string
        )
        guard result.source != storage.string else { return }
        let target = targetCell(for: result.selection, in: result.source)
        coordinator?.applyExternalTableEdit(result, keepFirstResponder: nil)
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.refresh()
            guard let target else { return }
            let overlay = self.tableViews.values
                .first(where: { $0.represents(target.table) })
            if let selectedRangeAfterReorder {
                overlay?.restoreBandSelection(
                    axis: axis,
                    range: selectedRangeAfterReorder,
                    address: target.address
                )
            } else {
                overlay?.deactivateTableSelection()
            }
            self.bandSelectionStateDidChange()
        }
    }

    func copyMarkdown(_ table: MarkdownTable) {
        guard let storage = textView?.textStorage,
              NSMaxRange(table.fullRange) <= storage.length else { return }
        UIPasteboard.general.string = (storage.string as NSString)
            .substring(with: table.fullRange)
            .trimmingCharacters(in: .newlines)
    }

    func copyCSV(_ table: MarkdownTable) {
        guard let storage = textView?.textStorage as? MarkdownStyler,
              let current = MarkdownTableParser.tables(in: storage.string).first(where: {
                  $0.fullRange.location == table.fullRange.location
              }) else { return }
        UIPasteboard.general.string = MarkdownTableExport.csv(current)
    }

    func select(_ table: MarkdownTable, address: MarkdownTableCellAddress) {
        coordinator?.selectTableCell(address, in: table)
    }

    var hasActiveCellEditor: Bool {
        activeCellEditor() != nil
    }

    func activeCellTextView() -> UITextView? {
        activeCellEditor()
    }

    func synchronizeActiveCellAfterHistory(in source: String) {
        guard let field = activeCellEditor(), let payload = field.tablePayload,
              let table = MarkdownTableParser.tables(in: source).first(where: { $0.fullRange.location == payload.table.fullRange.location }) else { return }
        let rows = [table.header] + table.bodyRows
        guard rows.indices.contains(payload.address.row) else { return }
        let value = rows[payload.address.row].cells.first(where: { $0.column == payload.address.column })?.text ?? ""
        let selection = NSRange(location: min(field.selectedRange.location, (value as NSString).length), length: 0)
        field.isSynchronizingSource = true
        field.text = value
        field.selectedRange = selection
        field.markdownStorage.cursorRange = selection
        field.isSynchronizingSource = false
        liveCellMeasurements[table.fullRange.location, default: [:]][payload.address] = field.currentMeasurement()
    }

    func activeCellLinkSelection() -> DocumentLinkEditorSelection? {
        guard let field = activeCellEditor(),
              let payload = field.tablePayload else { return nil }
        let source = field.markdownStorage.string as NSString
        let range = MarkdownSyntax.clamped(
            field.selectedRange,
            length: source.length
        )
        return DocumentLinkEditorSelection(
            tableLocation: payload.table.fullRange.location,
            address: payload.address,
            range: range,
            selectedText: range.length > 0
                ? source.substring(with: range)
                : ""
        )
    }

    func focusCell(
        tableLocation: Int,
        address: MarkdownTableCellAddress,
        range: NSRange
    ) {
        refresh()
        guard let overlay = tableViews.values.first(where: {
            $0.representsTable(at: tableLocation)
        }),
        let field = overlay.focusCell(address) else { return }
        let selection = MarkdownSyntax.clamped(
            range,
            length: field.markdownStorage.length
        )
        field.selectedRange = selection
        field.markdownStorage.cursorRange = selection
        updateMeasurement(for: field)
        refresh()
        reveal(field)
    }

    @discardableResult
    func performToolbarActionInActiveCell(_ action: ToolbarAction) -> Bool {
        guard let field = activeCellEditor() else { return false }
        guard action.isSupportedInTableCell else { return true }
        let source = field.markdownStorage.string
        let result = action.apply(to: source, selection: field.selectedRange)
        guard result.source != source || result.selection != field.selectedRange else {
            return true
        }
        let diff = TextDiff.minimal(from: source, to: result.source)
        if let start = field.position(
            from: field.beginningOfDocument,
            offset: diff.range.location
        ),
        let end = field.position(from: start, offset: diff.range.length),
        let textRange = field.textRange(from: start, to: end) {
            field.replace(textRange, withText: diff.replacement)
        } else {
            field.markdownStorage.replaceCharacters(
                in: diff.range,
                with: diff.replacement
            )
        }
        field.selectedRange = result.selection
        field.markdownStorage.cursorRange = result.selection
        cellTextDidChange(field)
        return true
    }

    private func activeCellEditor() -> MarkdownTableCellTextView? {
        tableViews.values.lazy.compactMap { $0.activeCellEditor() }.first
    }

    fileprivate func preferredContentSizeCategoryDidChange() {
        liveCellMeasurements.removeAll()
        textView?.setNeedsLayout()
        refresh()
    }

    fileprivate func requestDocumentLink() {
        coordinator?.requestDocumentLink()
    }

    fileprivate func move(from field: MarkdownTableCellTextView, backward: Bool) {
        guard let payload = field.tablePayload else { return }
        if let address = adjacentAddress(from: payload.address,
                                         table: payload.table,
                                         backward: backward) {
            focus(address: address, in: payload.table)
        } else if !backward {
            perform(.addRowBelow, table: payload.table, address: payload.address)
        }
    }

    fileprivate func move(
        from field: MarkdownTableCellTextView,
        direction: MarkdownTableKeyboardNavigation.Direction
    ) {
        guard let payload = field.tablePayload,
              let address = MarkdownTableKeyboardNavigation.adjacent(
                  from: payload.address,
                  rowCount: payload.table.bodyRows.count + 1,
                  columnCount: payload.table.columnCount,
                  direction: direction
              ) else { return }
        focus(address: address, in: payload.table)
    }

    private func focus(address: MarkdownTableCellAddress, in table: MarkdownTable) {
        select(table, address: address)
        let field = tableViews.values
            .first(where: { $0.represents(table) })?
            .focusCell(address)
        if let field {
            reveal(field)
        }
    }

    private func reveal(_ field: UIView) {
        DispatchQueue.main.async { [weak self, weak field] in
            guard let self,
                  let textView = self.textView,
                  let field else { return }
            guard field.isFirstResponder else { return }
            field.superview?.layoutIfNeeded()
            (field.superview?.superview as? MarkdownTableViewport)?.revealColumn(containing: field.frame)
            let scrollView = textView.enclosingDocumentScrollView ?? textView
            let target: CGRect
            if let input = field as? UITextView,
               input.isFirstResponder,
               let end = input.selectedTextRange?.end {
                // Reveal the insertion point, not the entire cell: a cell
                // can grow taller than the viewport after several Returns.
                target = input.caretRect(for: end).insetBy(dx: -8, dy: -24)
            } else {
                target = field.bounds.insetBy(dx: 0, dy: -24)
            }
            scrollView.scrollRectToVisible(scrollView.convert(target, from: field), animated: false)
        }
    }

    private func adjacentAddress(from address: MarkdownTableCellAddress,
                                 table: MarkdownTable,
                                 backward: Bool) -> MarkdownTableCellAddress? {
        let rowCount = table.bodyRows.count + 1
        guard rowCount > 0, table.columnCount > 0 else { return nil }
        if backward {
            if address.column > 0 {
                return MarkdownTableCellAddress(row: address.row, column: address.column - 1)
            }
            if address.row > 0 {
                return MarkdownTableCellAddress(row: address.row - 1, column: table.columnCount - 1)
            }
            return nil
        }
        if address.column + 1 < table.columnCount {
            return MarkdownTableCellAddress(row: address.row, column: address.column + 1)
        }
        if address.row + 1 < rowCount {
            return MarkdownTableCellAddress(row: address.row + 1, column: 0)
        }
        return nil
    }

    private func targetCell(for selection: NSRange,
                            in source: String) -> (table: MarkdownTable, address: MarkdownTableCellAddress)? {
        guard let table = MarkdownTableParser.table(containing: selection, in: source),
              let row = MarkdownTableParser.row(containing: selection, in: table),
              let cell = MarkdownTableParser.cell(containing: selection, in: table),
              let address = MarkdownTableParser.address(for: row, cell: cell, in: table) else {
            return nil
        }
        return (table, address)
    }

    private func selection(for address: MarkdownTableCellAddress, in table: MarkdownTable) -> NSRange {
        let row: MarkdownTableRow
        if address.row == 0 {
            row = table.header
        } else if !table.bodyRows.isEmpty {
            row = table.bodyRows[min(max(0, address.row - 1), table.bodyRows.count - 1)]
        } else {
            row = table.header
        }
        let cell = row.cells.first(where: { $0.column == address.column }) ?? row.cells.first
        return cell.map { NSRange(location: $0.contentRange.location, length: $0.contentRange.length) }
            ?? NSRange(location: table.fullRange.location, length: 0)
    }
}

private final class MarkdownTableHandleGestureRecognizer: UIGestureRecognizer {
    var axisResolver: ((CGPoint) -> MarkdownTableReorderAxis?)?
    private(set) var claimedAxis: MarkdownTableReorderAxis?
    private var trackedTouch: UITouch?

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent) {
        guard state == .possible,
              trackedTouch == nil,
              touches.count == 1,
              let touch = touches.first,
              let view else {
            state = .failed
            return
        }
        let point = touch.location(in: view)
        guard let axis = axisResolver?(point) else {
            state = .failed
            return
        }
        trackedTouch = touch
        claimedAxis = axis
        // Claim the handle touch synchronously. Timer-backed recognizers can
        // lose very fast taps to UITextView's selection gestures before their
        // state changes.
        state = .began
    }

    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent) {
        guard let trackedTouch, touches.contains(trackedTouch) else { return }
        state = .changed
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent) {
        guard let trackedTouch, touches.contains(trackedTouch) else { return }
        state = .ended
    }

    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent) {
        guard let trackedTouch, touches.contains(trackedTouch) else { return }
        state = .cancelled
    }

    override func reset() {
        trackedTouch = nil
        claimedAxis = nil
        super.reset()
    }
}

private final class MarkdownTableHandleView: UIView {
    private let axis: MarkdownTableReorderAxis
    private let dotsLayer = CAShapeLayer()
    var onActivate: (() -> Void)?
    var foregroundColor: UIColor = .secondaryLabel {
        didSet {
            dotsLayer.fillColor = foregroundColor.cgColor
        }
    }

    init(axis: MarkdownTableReorderAxis) {
        self.axis = axis
        super.init(frame: .zero)
        backgroundColor = .clear
        isAccessibilityElement = true
        accessibilityTraits = .button
        layer.addSublayer(dotsLayer)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        dotsLayer.frame = bounds
        let dotDiameter = MarkdownTableVisualMetrics.handleDotDiameter
        let spacing: CGFloat = 6
        let path = UIBezierPath()
        for offset in [-spacing, 0, spacing] {
            let center = axis == .row
                ? CGPoint(x: bounds.midX, y: bounds.midY + offset)
                : CGPoint(x: bounds.midX + offset, y: bounds.midY)
            path.append(UIBezierPath(
                ovalIn: CGRect(
                    x: center.x - dotDiameter / 2,
                    y: center.y - dotDiameter / 2,
                    width: dotDiameter,
                    height: dotDiameter
                )
            ))
        }
        dotsLayer.path = path.cgPath
        dotsLayer.fillColor = foregroundColor.cgColor
    }

    override func point(inside point: CGPoint, with event: UIEvent?) -> Bool {
        bounds.contains(point)
    }

    override func accessibilityActivate() -> Bool {
        onActivate?()
        return onActivate != nil
    }
}

private final class MarkdownTableSelectionGripButton: UIButton {
    private let dotLayer = CAShapeLayer()

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .clear
        layer.addSublayer(dotLayer)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        dotLayer.frame = bounds
        let dotRect = CGRect(
            x: bounds.midX - MarkdownTableVisualMetrics.selectionGripDiameter / 2,
            y: bounds.midY - MarkdownTableVisualMetrics.selectionGripDiameter / 2,
            width: MarkdownTableVisualMetrics.selectionGripDiameter,
            height: MarkdownTableVisualMetrics.selectionGripDiameter
        )
        dotLayer.path = UIBezierPath(ovalIn: dotRect).cgPath
        dotLayer.fillColor = tintColor.cgColor
    }

    override func tintColorDidChange() {
        super.tintColorDidChange()
        dotLayer.fillColor = tintColor.cgColor
    }
}

@MainActor
private final class MarkdownTableOverlayView: UIView,
                                              @preconcurrency UIEditMenuInteractionDelegate,
                                              UIGestureRecognizerDelegate {
    private struct BandSelection: Equatable {
        let axis: MarkdownTableReorderAxis
        var range: ClosedRange<Int>
    }

    private struct ReorderPreview {
        let axis: MarkdownTableReorderAxis
        let source: ClosedRange<Int>
        let selectionBeforeDrag: BandSelection?
        let preservesSelection: Bool
        var destination: Int
    }

    private var table: MarkdownTable?
    private var geometry: MarkdownTableOverlayGeometry?
    private weak var target: MarkdownTableOverlayController?
    private var cellFields: [MarkdownTableCellAddress: MarkdownTableCellTextView] = [:]
    private let surfaceLayer = CAShapeLayer()
    private let headerLayer = CAShapeLayer()
    private let selectionLayer = CAShapeLayer()
    private let bandSelectionLayer = CAShapeLayer()
    private let rowGutter = UIView()
    private let rowSelectionCapLayer = CAShapeLayer()
    private let columnSelectionCapLayer = CAShapeLayer()
    private let gridLayer = CAShapeLayer()
    private let rowHandle = MarkdownTableHandleView(axis: .row)
    private let columnHandle = MarkdownTableHandleView(axis: .column)
    private lazy var handleInteractionRecognizer = MarkdownTableHandleGestureRecognizer(
        target: self,
        action: #selector(handleInteraction(_:))
    )
    private let selectionStartGrip = MarkdownTableSelectionGripButton(frame: .zero)
    private let selectionEndGrip = MarkdownTableSelectionGripButton(frame: .zero)
    private lazy var editMenuInteraction = UIEditMenuInteraction(delegate: self)
    private var pendingEditMenu: UIMenu?
    private var pendingEditMenuTargetRect: CGRect = .zero
    private var isEditMenuPresented = false
    private var isEditMenuDismissing = false
    private var documentGesturesEnabledBeforeMenu: [UIGestureRecognizer] = []
    private var bandSelection: BandSelection?
    private var reorderPreview: ReorderPreview?
    private weak var dragContainer: UIView?
    private weak var dragSnapshot: UIView?
    private weak var dragHandleSnapshot: UIView?
    private var dragNeighborSnapshots: [Int: UIView] = [:]
    private var dragStartFrame: CGRect = .zero
    private var selectionGripAnchor: Int?
    private var selectionBeforeGrip: BandSelection?
    private var activeAddress: MarkdownTableCellAddress?
    private var handleInteractionStart: CGPoint?
    private var handleInteractionAxis: MarkdownTableReorderAxis?
    private var handleInteractionBecameDrag = false
    private var handleInteractionRejected = false
    private weak var hostTextView: MarkdownInternalTextView?
    private var competingDocumentGestures: [UIGestureRecognizer] = []
    private var suspendedDocumentGestures: [UIGestureRecognizer] = []
    private var hostTextViewWasSelectable: Bool?
    private var hostTextViewWasEditable: Bool?
    private var handleTouchGeneration = 0

    var isEditing: Bool {
        selectedAddress() != nil
    }

    var hasActiveInteraction: Bool {
        selectedAddress() != nil || bandSelection != nil
    }

    var hasBandSelection: Bool {
        bandSelection != nil
    }

    override init(frame: CGRect) {
        super.init(frame: frame)
        isOpaque = false
        backgroundColor = .clear
        clipsToBounds = false
        layer.addSublayer(surfaceLayer)
        layer.addSublayer(headerLayer)
        layer.addSublayer(selectionLayer)
        layer.addSublayer(gridLayer)
        rowGutter.layer.addSublayer(rowSelectionCapLayer)
        addSubview(rowGutter)
        layer.addSublayer(columnSelectionCapLayer)
        layer.addSublayer(bandSelectionLayer)
        configureHandle(rowHandle, id: "markdown.table.row.menu")
        configureHandle(columnHandle, id: "markdown.table.column.menu")
        rowHandle.onActivate = { [weak self] in
            self?.handleHandleTap(axis: .row)
        }
        columnHandle.onActivate = { [weak self] in
            self?.handleHandleTap(axis: .column)
        }
        handleInteractionRecognizer.name = "markdown.table.interaction.handle"
        handleInteractionRecognizer.cancelsTouchesInView = true
        handleInteractionRecognizer.delaysTouchesBegan = false
        configureSelectionGrip(selectionStartGrip,
                               id: "markdown.table.selection.start",
                               action: #selector(handleSelectionStartDrag(_:)))
        configureSelectionGrip(selectionEndGrip,
                               id: "markdown.table.selection.end",
                               action: #selector(handleSelectionEndDrag(_:)))
        addSubview(rowHandle)
        addSubview(columnHandle)
        addSubview(selectionStartGrip)
        addSubview(selectionEndGrip)
        addInteraction(editMenuInteraction)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func uninstall() {
        let viewport = superview as? MarkdownTableViewport
        removeFromSuperview()
        viewport?.removeFromSuperview()
    }

    override func removeFromSuperview() {
        handleInteractionRecognizer.view?.removeGestureRecognizer(
            handleInteractionRecognizer
        )
        super.removeFromSuperview()
    }

    override func point(inside point: CGPoint, with event: UIEvent?) -> Bool {
        if super.point(inside: point, with: event) {
            return true
        }
        let controls = [rowHandle, columnHandle, selectionStartGrip, selectionEndGrip]
        return controls.contains { control in
            !control.isHidden && control.alpha > 0.01 && control.frame.contains(point)
        }
    }

    override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
        // UITextView installs ancestor selection gestures that otherwise win
        // stationary touches in the handle lanes. Route those lanes directly
        // to their controls before considering cell editors or the document.
        for control in [selectionEndGrip, selectionStartGrip, columnHandle, rowHandle]
            where !control.isHidden && control.alpha > 0.01 {
            let controlPoint = control.convert(point, from: self)
            if control.point(inside: controlPoint, with: event) {
                return control
            }
        }
        return super.hitTest(point, with: event)
    }

    func configure(table: MarkdownTable,
                   geometry: MarkdownTableOverlayGeometry,
                   textView: MarkdownInternalTextView,
                   target: MarkdownTableOverlayController) {
        self.table = table
        self.geometry = geometry
        self.target = target
        hostTextView = textView
        installHandleInteraction(in: textView)
        prioritizeTableDrags(over: textView.panGestureRecognizer)
        if let viewport = superview as? MarkdownTableViewport {
            prioritizeTableDrags(over: viewport.panGestureRecognizer)
        }
        if let documentScrollPan = textView.enclosingDocumentScrollView?.panGestureRecognizer {
            prioritizeTableDrags(over: documentScrollPan)
        }
        rebuildCells(table: table, geometry: geometry, textView: textView, target: target)
        if let editingAddress = editingAddress() {
            activeAddress = editingAddress
        }
        normalizeBandSelection(for: table)
        updateHandles(table: table, geometry: geometry)
        setNeedsLayout()
    }

    private func prioritizeTableDrags(over scrollPan: UIPanGestureRecognizer) {
        scrollPan.require(toFail: handleInteractionRecognizer)
        for control in [selectionStartGrip, selectionEndGrip] {
            for gesture in control.gestureRecognizers ?? [] {
                scrollPan.require(toFail: gesture)
            }
        }
    }

    private func installHandleInteraction(in textView: MarkdownInternalTextView) {
        let interactionView: UIView = textView.enclosingDocumentScrollView
            ?? textView.superview
            ?? textView
        if handleInteractionRecognizer.view !== interactionView {
            handleInteractionRecognizer.view?.removeGestureRecognizer(
                handleInteractionRecognizer
            )
            interactionView.addGestureRecognizer(handleInteractionRecognizer)
        }
        var gestureOwner: UIView? = textView
        var competing: [UIGestureRecognizer] = []
        while let owner = gestureOwner {
            for documentGesture in owner.gestureRecognizers ?? []
            where documentGesture !== handleInteractionRecognizer
                && documentGesture.name != "markdown.table.interaction.handle" {
                documentGesture.require(toFail: handleInteractionRecognizer)
                competing.append(documentGesture)
            }
            if owner === interactionView {
                break
            }
            gestureOwner = owner.superview
        }
        competingDocumentGestures = competing
        handleInteractionRecognizer.axisResolver = { [weak self, weak interactionView] point in
            guard let self, let interactionView else { return nil }
            let overlayPoint = self.convert(point, from: interactionView)
            return self.handleAxis(at: overlayPoint)
        }
    }

    func clearBandSelectionIfInactive() {
        guard editingAddress() == nil, bandSelection == nil else { return }
        activeAddress = nil
        guard let table, let geometry else { return }
        updateHandles(table: table, geometry: geometry)
        drawGrid(geometry: geometry)
    }

    func activateCell(_ address: MarkdownTableCellAddress) {
        activeAddress = address
        clearBandSelection(deactivate: false)
    }

    func restoreBandSelection(axis: MarkdownTableReorderAxis,
                              range: ClosedRange<Int>,
                              address: MarkdownTableCellAddress) {
        activeAddress = address
        bandSelection = BandSelection(axis: axis, range: range)
        cellFields.values.forEach { $0.resignFirstResponder() }
        if let table {
            normalizeBandSelection(for: table)
        }
        guard let table, let geometry else {
            target?.bandSelectionStateDidChange()
            return
        }
        updateHandles(table: table, geometry: geometry)
        drawGrid(geometry: geometry)
        target?.bandSelectionStateDidChange()
    }

    func deactivateTableSelection() {
        activeAddress = nil
        clearBandSelection(deactivate: true)
    }

    func resignCellEditors() {
        cellFields.values.forEach { $0.resignFirstResponder() }
    }

    func containsGridPoint(_ point: CGPoint, in textView: UIView?) -> Bool {
        guard let textView, let geometry else { return false }
        var visible = geometry.gridRect
        visible.origin.x += horizontalOffset
        visible.size.width = geometry.viewportWidth - geometry.gridRect.minX
        return visible.contains(convert(point, from: textView))
    }

    private func clearBandSelection(deactivate: Bool) {
        if deactivate {
            activeAddress = nil
        }
        bandSelection = nil
        selectionGripAnchor = nil
        selectionBeforeGrip = nil
        pendingEditMenu = nil
        if isEditMenuPresented && !isEditMenuDismissing {
            editMenuInteraction.dismissMenu()
        }
        target?.bandSelectionStateDidChange()
        guard let table, let geometry else { return }
        updateHandles(table: table, geometry: geometry)
        drawGrid(geometry: geometry)
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        guard let table, let geometry else { return }
        drawGrid(geometry: geometry)
        layoutCells(geometry: geometry)
        updateHandles(table: table, geometry: geometry)
    }

    private func normalizeBandSelection(for table: MarkdownTable) {
        guard var selection = bandSelection else { return }
        let maximum = selection.axis == .row
            ? table.bodyRows.count
            : max(0, table.columnCount - 1)
        let minimum = selection.axis == .row ? 0 : 0
        let lower = min(max(minimum, selection.range.lowerBound), maximum)
        let upper = min(max(lower, selection.range.upperBound), maximum)
        selection.range = lower...upper
        bandSelection = selection
    }

    private func rebuildCells(table: MarkdownTable,
                              geometry: MarkdownTableOverlayGeometry,
                              textView: MarkdownInternalTextView,
                              target: MarkdownTableOverlayController) {
        let rows = [table.header] + table.bodyRows
        var live = Set<MarkdownTableCellAddress>()
        for (rowIndex, row) in rows.enumerated() {
            for column in 0..<geometry.columnCount {
                let address = MarkdownTableCellAddress(row: rowIndex, column: column)
                live.insert(address)
                let textRole: MarkdownTextRole = rowIndex == 0 ? .tableHeader : .body
                let field = cellFields[address]
                    ?? makeField(textRole: textRole, textView: textView, target: target)
                field.tablePayload = MarkdownTableFieldPayload(table: table, address: address)
                if !field.isFirstResponder {
                    let source = row.cells.first(where: { $0.column == column })?.text ?? ""
                    field.isSynchronizingSource = true
                    if field.text != source {
                        field.text = source
                    }
                    field.markdownStorage.cursorRange = NSRange(
                        location: NSNotFound,
                        length: 0
                    )
                    field.isSynchronizingSource = false
                }
                field.textAlignment = alignment(for: table.alignments[safe: column] ?? .none)
                let header = table.header.cells
                    .first(where: { $0.column == column })?
                    .text ?? ""
                field.accessibilityLabel = MarkdownTableAccessibility.cellLabel(
                    row: rowIndex,
                    column: column,
                    header: header
                )
                field.accessibilityHint = "Table cell. Double-tap to edit."
                field.accessibilityCustomActions =
                    rowAccessibilityActions(
                        table: table,
                        address: address,
                        range: rowIndex...rowIndex
                    )
                    + columnAccessibilityActions(
                        table: table,
                        address: address,
                        range: column...column
                    )
                field.accessibilityIdentifier = "markdown.table.cell.\(rowIndex).\(column)"
                cellFields[address] = field
            }
        }

        for (address, field) in cellFields where !live.contains(address) {
            field.removeFromSuperview()
            cellFields[address] = nil
        }
    }

    private func makeField(textRole: MarkdownTextRole,
                           textView: MarkdownInternalTextView,
                           target: MarkdownTableOverlayController) -> MarkdownTableCellTextView {
        let field = MarkdownTableCellTextView(textRole: textRole)
        field.font = MarkdownTableVisualMetrics.preferredFont(for: textRole)
        field.backgroundColor = .clear
        field.textContentType = nil
        field.autocorrectionType = .no
        field.smartDashesType = .no
        field.tintColor = UIColor(ListsTokens.accent)
        field.smartQuotesType = .no
        field.smartInsertDeleteType = .no
        field.spellCheckingType = .no
        field.returnKeyType = .default
        field.adjustsFontForContentSizeCategory = true
        field.isScrollEnabled = false
        field.alwaysBounceVertical = false
        field.textContainerInset = .zero
        field.textContainer.lineFragmentPadding = 0
        field.showsVerticalScrollIndicator = false
        field.showsHorizontalScrollIndicator = false
        field.editingBar = textView.editingBar
        field.delegate = target
        field.tableController = target
        insertSubview(field, belowSubview: rowGutter)
        return field
    }

    private func rowAccessibilityActions(
        table: MarkdownTable,
        address: MarkdownTableCellAddress,
        range: ClosedRange<Int>
    ) -> [UIAccessibilityCustomAction] {
        var actions = [
            accessibilityAction(
                "Add Row Above",
                command: .addRowAbove,
                table: table,
                address: address,
                range: range
            ),
            accessibilityAction(
                "Add Row Below",
                command: .addRowBelow,
                table: table,
                address: address,
                range: range
            )
        ]
        if range.lowerBound > 0 {
            actions.append(accessibilityAction(
                "Move Row Up",
                command: .moveRowUp,
                table: table,
                address: address,
                range: range
            ))
        }
        if range.upperBound < table.bodyRows.count {
            actions.append(accessibilityAction(
                "Move Row Down",
                command: .moveRowDown,
                table: table,
                address: address,
                range: range
            ))
        }
        if range.count < table.bodyRows.count + 1 {
            actions.append(accessibilityAction(
                "Delete Row",
                command: .deleteRow,
                table: table,
                address: address,
                range: range
            ))
        }
        return actions
    }

    private func columnAccessibilityActions(
        table: MarkdownTable,
        address: MarkdownTableCellAddress,
        range: ClosedRange<Int>
    ) -> [UIAccessibilityCustomAction] {
        var actions = [
            accessibilityAction(
                "Add Column Before",
                command: .addColumnBefore,
                table: table,
                address: address,
                range: range
            ),
            accessibilityAction(
                "Add Column After",
                command: .addColumnAfter,
                table: table,
                address: address,
                range: range
            )
        ]
        if range.lowerBound > 0 {
            actions.append(accessibilityAction(
                "Move Column Left",
                command: .moveColumnLeft,
                table: table,
                address: address,
                range: range
            ))
        }
        if range.upperBound + 1 < table.columnCount {
            actions.append(accessibilityAction(
                "Move Column Right",
                command: .moveColumnRight,
                table: table,
                address: address,
                range: range
            ))
        }
        if range.count < table.columnCount {
            actions.append(accessibilityAction(
                "Delete Column",
                command: .deleteColumn,
                table: table,
                address: address,
                range: range
            ))
        }
        return actions
    }

    private func accessibilityAction(
        _ name: String,
        command: MarkdownTableCommand,
        table: MarkdownTable,
        address: MarkdownTableCellAddress,
        range: ClosedRange<Int>
    ) -> UIAccessibilityCustomAction {
        UIAccessibilityCustomAction(name: name) { [weak self, weak target] _ in
            guard let target else { return false }
            self?.bandSelection = nil
            target.bandSelectionStateDidChange()
            target.perform(
                command,
                table: table,
                address: address,
                selectedRange: range
            )
            return true
        }
    }

    private func layoutCells(geometry: MarkdownTableOverlayGeometry) {
        let cellWidth = geometry.gridRect.width / CGFloat(max(1, geometry.columnCount))
        let inset = UIEdgeInsets(top: MarkdownTableVisualMetrics.verticalCellPadding,
                                 left: MarkdownTableVisualMetrics.horizontalCellPadding,
                                 bottom: MarkdownTableVisualMetrics.verticalCellPadding,
                                 right: MarkdownTableVisualMetrics.horizontalCellPadding)
        for (address, field) in cellFields {
            guard let row = geometry.rowRects[safe: address.row] else { continue }
            field.frame = CGRect(x: geometry.gridRect.minX + CGFloat(address.column) * cellWidth,
                                 y: row.minY,
                                 width: cellWidth,
                                 height: row.height)
                .inset(by: inset)
        }
    }

    private var horizontalOffset: CGFloat { (superview as? MarkdownTableViewport)?.contentOffset.x ?? 0 }

    /// Keep the row control in the margin without rebuilding text views or
    /// accessibility menus on every frame of a horizontal scroll.
    func viewportDidScroll() {
        guard let geometry else { return }
        let offset = horizontalOffset
        rowGutter.frame = CGRect(x: offset, y: 0, width: geometry.gridRect.minX, height: bounds.height)
        rowGutter.backgroundColor = offset > 0 ? .systemBackground : .clear
        rowGutter.isUserInteractionEnabled = offset > 0
        guard !rowHandle.isHidden else { return }
        rowHandle.center.x = offset + MarkdownTableVisualMetrics.rowHandleGlyphCenterX(gridMinX: geometry.gridRect.minX)
        let visibleX = offset + geometry.gridRect.minX ... offset + geometry.viewportWidth
        columnHandle.isHidden = !visibleX.contains(columnHandle.center.x)
        if bandSelection?.axis == .row {
            let midX = offset + (geometry.gridRect.minX + geometry.viewportWidth) / 2
            selectionStartGrip.center.x = midX
            selectionEndGrip.center.x = midX
        }
    }

    private func updateHandles(table: MarkdownTable, geometry: MarkdownTableOverlayGeometry) {
        defer { viewportDidScroll() }
        guard let address = selectedAddress() else {
            rowHandle.isHidden = true
            columnHandle.isHidden = true
            selectionStartGrip.isHidden = true
            selectionEndGrip.isHidden = true
            return
        }
        rowHandle.isHidden = false
        columnHandle.isHidden = false
        let rowRect = geometry.rowRects[safe: address.row] ?? geometry.rowRects.first ?? bounds
        let cellWidth = geometry.gridRect.width / CGFloat(max(1, geometry.columnCount))
        let hitSize = MarkdownTableVisualMetrics.handleHitSize
        var rowVisualCenter = CGPoint(
            x: MarkdownTableVisualMetrics.rowHandleGlyphCenterX(
                gridMinX: geometry.gridRect.minX
            ),
            y: rowRect.midY
        )
        var columnVisualCenter = CGPoint(
            x: geometry.gridRect.minX
                + CGFloat(address.column) * cellWidth
                + cellWidth / 2,
            y: MarkdownTableVisualMetrics.columnHandleGlyphCenterY(
                gridMinY: geometry.gridRect.minY
            )
        )
        if let selection = bandSelection,
           let selectedRect = selectionRect(for: selection, geometry: geometry) {
            switch selection.axis {
            case .row:
                rowVisualCenter.y = selectedRect.midY
            case .column:
                columnVisualCenter.x = selectedRect.midX
            }
        }
        rowHandle.frame = CGRect(
            x: rowVisualCenter.x - hitSize / 2,
            y: rowVisualCenter.y - hitSize / 2,
            width: hitSize,
            height: hitSize
        )
        columnHandle.frame = CGRect(
            x: columnVisualCenter.x - hitSize / 2,
            y: columnVisualCenter.y - hitSize / 2,
            width: hitSize,
            height: hitSize
        )
        styleHandle(rowHandle, selected: bandSelection?.axis == .row)
        styleHandle(columnHandle, selected: bandSelection?.axis == .column)
        rowHandle.accessibilityLabel = address.row == 0
            ? "Header row actions"
            : "Row \(address.row) actions and reorder"
        columnHandle.accessibilityLabel = "Column \(address.column + 1) actions and reorder"
        rowHandle.accessibilityHint = address.row == 0
            ? "Tap to select the header row"
            : "Tap to select, drag to reorder, or tap again for table actions"
        columnHandle.accessibilityHint = "Tap to select, drag to reorder, or tap again for table actions"
        let rowRange: ClosedRange<Int>
        if let selection = bandSelection, selection.axis == .row {
            rowRange = selection.range
        } else {
            rowRange = address.row...address.row
        }
        let columnRange: ClosedRange<Int>
        if let selection = bandSelection, selection.axis == .column {
            columnRange = selection.range
        } else {
            columnRange = address.column...address.column
        }
        rowHandle.accessibilityCustomActions = rowAccessibilityActions(
            table: table,
            address: address,
            range: rowRange
        )
        columnHandle.accessibilityCustomActions = columnAccessibilityActions(
            table: table,
            address: address,
            range: columnRange
        )
        bringSubviewToFront(rowHandle)
        bringSubviewToFront(columnHandle)
        bringSubviewToFront(selectionStartGrip)
        bringSubviewToFront(selectionEndGrip)
    }

    private func styleHandle(_ handle: MarkdownTableHandleView, selected: Bool) {
        handle.foregroundColor = selected ? .white : .secondaryLabel
        handle.setNeedsLayout()
    }

    private func selectionRect(for selection: BandSelection,
                               geometry: MarkdownTableOverlayGeometry) -> CGRect? {
        switch selection.axis {
        case .row:
            guard let first = geometry.rowRects[safe: selection.range.lowerBound],
                  let last = geometry.rowRects[safe: selection.range.upperBound] else { return nil }
            return CGRect(x: geometry.gridRect.minX,
                          y: first.minY,
                          width: geometry.gridRect.width,
                          height: last.maxY - first.minY)
        case .column:
            let width = geometry.gridRect.width / CGFloat(max(1, geometry.columnCount))
            return CGRect(
                x: geometry.gridRect.minX + CGFloat(selection.range.lowerBound) * width,
                y: geometry.gridRect.minY,
                width: CGFloat(selection.range.count) * width,
                height: geometry.gridRect.height
            )
        }
    }

    private func editingAddress() -> MarkdownTableCellAddress? {
        cellFields.first(where: { $0.value.isFirstResponder })?.key
    }

    private func selectedAddress() -> MarkdownTableCellAddress? {
        editingAddress() ?? activeAddress
    }

    func represents(_ table: MarkdownTable) -> Bool {
        self.table?.fullRange.location == table.fullRange.location
    }

    func representsTable(at location: Int) -> Bool {
        table?.fullRange.location == location
    }

    func commandOrigin(at address: MarkdownTableCellAddress) -> DocumentEditorFocusTarget? {
        guard let table, let field = cellFields[address] else { return nil }
        let range = MarkdownSyntax.clamped(field.selectedRange, length: field.markdownStorage.length)
        return .tableCell(tableLocation: table.fullRange.location, address: address, range: range)
    }

    func focusCell(_ address: MarkdownTableCellAddress) -> MarkdownTableCellTextView? {
        activeAddress = address
        let field = cellFields[address]
        field?.becomeFirstResponder()
        return field
    }

    func activeCellEditor() -> MarkdownTableCellTextView? {
        cellFields.values.first(where: \.isFirstResponder)
    }

    private func drawGrid(geometry: MarkdownTableOverlayGeometry) {
        let roundedPath = UIBezierPath(
            roundedRect: geometry.gridRect,
            cornerRadius: MarkdownTableVisualMetrics.cornerRadius
        )
        surfaceLayer.frame = bounds
        surfaceLayer.path = roundedPath.cgPath
        surfaceLayer.fillColor = UIColor.clear.cgColor
        surfaceLayer.strokeColor = UIColor.separator.withAlphaComponent(0.75).cgColor
        surfaceLayer.lineWidth = 0.5

        headerLayer.frame = bounds
        headerLayer.path = UIBezierPath(rect: geometry.rowRects.first ?? .zero).cgPath
        headerLayer.fillColor = UIColor.clear.cgColor
        headerLayer.mask = shapeMask(path: roundedPath.cgPath)

        selectionLayer.frame = bounds
        if let preview = reorderPreview {
            let previewRect: CGRect?
            switch preview.axis {
            case .row:
                previewRect = geometry.rowRects[safe: preview.destination]
            case .column:
                let cellWidth = geometry.gridRect.width / CGFloat(max(1, geometry.columnCount))
                previewRect = CGRect(
                    x: geometry.gridRect.minX + CGFloat(preview.destination) * cellWidth,
                    y: geometry.gridRect.minY,
                    width: cellWidth,
                    height: geometry.gridRect.height
                )
            }
            selectionLayer.path = previewRect.map { UIBezierPath(rect: $0).cgPath }
            selectionLayer.fillColor = UIColor.tintColor.withAlphaComponent(0.18).cgColor
        } else if bandSelection == nil,
                  let address = editingAddress(),
                  let row = geometry.rowRects[safe: address.row] {
            let cellWidth = geometry.gridRect.width / CGFloat(max(1, geometry.columnCount))
            let cell = CGRect(x: geometry.gridRect.minX + CGFloat(address.column) * cellWidth,
                              y: row.minY,
                              width: cellWidth,
                              height: row.height)
            selectionLayer.path = UIBezierPath(rect: cell).cgPath
            selectionLayer.fillColor = UIColor.tintColor.withAlphaComponent(0.10).cgColor
        } else {
            selectionLayer.path = nil
        }
        selectionLayer.mask = shapeMask(path: roundedPath.cgPath)

        gridLayer.frame = bounds
        gridLayer.fillColor = UIColor.clear.cgColor
        gridLayer.strokeColor = UIColor.separator.withAlphaComponent(0.75).cgColor
        gridLayer.lineWidth = 0.5

        let path = UIBezierPath()
        for rect in geometry.rowRects {
            path.move(to: CGPoint(x: geometry.gridRect.minX, y: rect.minY))
            path.addLine(to: CGPoint(x: geometry.gridRect.maxX, y: rect.minY))
        }
        path.move(to: CGPoint(x: geometry.gridRect.minX, y: geometry.gridRect.maxY))
        path.addLine(to: CGPoint(x: geometry.gridRect.maxX, y: geometry.gridRect.maxY))

        let cellWidth = geometry.gridRect.width / CGFloat(max(1, geometry.columnCount))
        for column in 0...geometry.columnCount {
            let x = geometry.gridRect.minX + CGFloat(column) * cellWidth
            path.move(to: CGPoint(x: x, y: geometry.gridRect.minY))
            path.addLine(to: CGPoint(x: x, y: geometry.gridRect.maxY))
        }
        gridLayer.path = path.cgPath
        gridLayer.mask = shapeMask(path: roundedPath.cgPath)
        updateBandSelectionAppearance(geometry: geometry)
    }

    private func updateBandSelectionAppearance(geometry: MarkdownTableOverlayGeometry) {
        bandSelectionLayer.frame = bounds
        rowSelectionCapLayer.frame = CGRect(origin: .zero, size: CGSize(width: geometry.gridRect.minX, height: bounds.height))
        columnSelectionCapLayer.frame = bounds
        guard reorderPreview == nil,
              let selection = bandSelection,
              let rect = selectionRect(for: selection, geometry: geometry) else {
            bandSelectionLayer.path = nil
            rowSelectionCapLayer.path = nil
            columnSelectionCapLayer.path = nil
            selectionStartGrip.isHidden = true
            selectionEndGrip.isHidden = true
            return
        }

        let accent = UIColor(ListsTokens.accent)
        let strokeWidth = MarkdownTableVisualMetrics.selectionStrokeWidth
        // Centre the outline on the grid lines. Insetting it by its own width
        // pushed the stroke into the 4 pt cell padding, where it touched the
        // first glyph of every cell in the selected band.
        bandSelectionLayer.path = UIBezierPath(rect: rect).cgPath
        bandSelectionLayer.fillColor = UIColor.clear.cgColor
        bandSelectionLayer.strokeColor = accent.cgColor
        bandSelectionLayer.lineWidth = strokeWidth

        let capExtent = MarkdownTableVisualMetrics.selectionCapExtent
        switch selection.axis {
        case .row:
            let capRect = CGRect(
                x: geometry.gridRect.minX
                    - MarkdownTableVisualMetrics.rowSelectionCapExtent,
                y: rect.minY,
                width: MarkdownTableVisualMetrics.rowSelectionCapExtent,
                height: rect.height
            )
            rowSelectionCapLayer.path = UIBezierPath(
                roundedRect: capRect,
                byRoundingCorners: [.topLeft, .bottomLeft],
                cornerRadii: CGSize(width: 6, height: 6)
            ).cgPath
            rowSelectionCapLayer.fillColor = accent.cgColor
            columnSelectionCapLayer.path = nil
        case .column:
            let capRect = CGRect(
                x: rect.minX,
                y: geometry.gridRect.minY - capExtent,
                width: rect.width,
                height: capExtent + strokeWidth
            )
            columnSelectionCapLayer.path = UIBezierPath(
                roundedRect: capRect,
                byRoundingCorners: [.topLeft, .topRight],
                cornerRadii: CGSize(width: 6, height: 6)
            ).cgPath
            columnSelectionCapLayer.fillColor = accent.cgColor
            rowSelectionCapLayer.path = nil
        }

        selectionStartGrip.isHidden = false
        selectionEndGrip.isHidden = false
        let start: CGPoint
        let end: CGPoint
        switch selection.axis {
        case .row:
            let midX = horizontalOffset + (geometry.gridRect.minX + geometry.viewportWidth) / 2
            start = CGPoint(x: midX, y: rect.minY)
            end = CGPoint(x: midX, y: rect.maxY)
        case .column:
            start = CGPoint(x: rect.minX, y: rect.midY)
            end = CGPoint(x: rect.maxX, y: rect.midY)
        }
        selectionStartGrip.frame = gripFrame(centeredAt: start)
        selectionEndGrip.frame = gripFrame(centeredAt: end)
        selectionStartGrip.accessibilityLabel = selection.axis == .row
            ? "Adjust first selected row"
            : "Adjust first selected column"
        selectionEndGrip.accessibilityLabel = selection.axis == .row
            ? "Adjust last selected row"
            : "Adjust last selected column"
    }

    private func gripFrame(centeredAt point: CGPoint) -> CGRect {
        CGRect(x: point.x - 22, y: point.y - 22, width: 44, height: 44)
    }

    private func shapeMask(path: CGPath) -> CAShapeLayer {
        let mask = CAShapeLayer()
        mask.frame = bounds
        mask.path = path
        return mask
    }

    private func rowMenu(table: MarkdownTable,
                         address: MarkdownTableCellAddress,
                         range: ClosedRange<Int>) -> UIMenu {
        UIMenu(children: [
            action("Add Row Above", "arrow.up.to.line", .addRowAbove, table, address, range: range),
            action("Add Row Below", "arrow.down.to.line", .addRowBelow, table, address, range: range),
            UIMenu(options: .displayInline, children: [
                action("Move Row Up", "arrow.up", .moveRowUp, table, address,
                       range: range,
                       range.lowerBound == 0 ? .disabled : []),
                action("Move Row Down", "arrow.down", .moveRowDown, table, address,
                       range: range,
                       range.upperBound >= table.bodyRows.count ? .disabled : [])
            ]),
            action("Delete Row", "minus", .deleteRow, table, address,
                   range: range,
                   range.count >= table.bodyRows.count + 1 ? [.disabled, .destructive] : .destructive)
        ])
    }

    private func columnMenu(table: MarkdownTable,
                            address: MarkdownTableCellAddress,
                            range: ClosedRange<Int>) -> UIMenu {
        UIMenu(children: [
            UIMenu(options: .displayInline, children: [
                action("Add Column Before", "arrow.left.to.line", .addColumnBefore, table, address, range: range),
                action("Add Column After", "arrow.right.to.line", .addColumnAfter, table, address, range: range),
                action("Delete Column", "minus", .deleteColumn, table, address, range: range, .destructive)
            ]),
            UIMenu(options: .displayInline, children: [
                action("Move Column Left", "arrow.left", .moveColumnLeft, table, address,
                       range: range,
                       range.lowerBound == 0 ? .disabled : []),
                action("Move Column Right", "arrow.right", .moveColumnRight, table, address,
                       range: range,
                       range.upperBound + 1 >= table.columnCount ? .disabled : [])
            ]),
            UIMenu(title: "Copy Table", image: UIImage(systemName: "doc.on.doc"), children: [
                copyAction("Copy as Markdown", "text.badge.checkmark", table) { target, table in
                    target.copyMarkdown(table)
                },
                copyAction("Copy as CSV", "tablecells", table) { target, table in
                    target.copyCSV(table)
                }
            ]),
            UIMenu(title: "Alignment", image: UIImage(systemName: "text.alignleft"), children: [
                action("Default", "text.alignleft", .setAlignment(.none), table, address, range: range),
                action("Left", "text.alignleft", .setAlignment(.left), table, address, range: range),
                action("Center", "text.aligncenter", .setAlignment(.center), table, address, range: range),
                action("Right", "text.alignright", .setAlignment(.right), table, address, range: range)
            ]),
            UIMenu(options: .displayInline, children: [
                action("Delete Table", "trash", .deleteTable, table, address, range: nil, .destructive)
            ])
        ])
    }

    private func action(_ title: String,
                        _ symbol: String,
                        _ command: MarkdownTableCommand,
                        _ table: MarkdownTable,
                        _ address: MarkdownTableCellAddress,
                        range: ClosedRange<Int>? = nil,
                        _ attributes: UIMenuElement.Attributes = []) -> UIAction {
        UIAction(title: title,
                 image: UIImage(systemName: symbol),
                 attributes: attributes) { [weak self, weak target] _ in
            self?.bandSelection = nil
            target?.bandSelectionStateDidChange()
            target?.perform(command, table: table, address: address, selectedRange: range)
        }
    }

    private func copyAction(_ title: String,
                            _ symbol: String,
                            _ table: MarkdownTable,
                            handler: @escaping (MarkdownTableOverlayController, MarkdownTable) -> Void) -> UIAction {
        UIAction(title: title, image: UIImage(systemName: symbol)) { [weak target] _ in
            guard let target else { return }
            handler(target, table)
        }
    }

    private func configureHandle(_ handle: MarkdownTableHandleView, id: String) {
        handle.foregroundColor = .secondaryLabel
        handle.accessibilityHint = "Tap to select and show table actions, or drag to reorder"
        handle.accessibilityIdentifier = id
    }

    private func configureSelectionGrip(_ button: MarkdownTableSelectionGripButton,
                                        id: String,
                                        action: Selector) {
        button.tintColor = UIColor(ListsTokens.accent)
        button.accessibilityIdentifier = id
        button.isHidden = true
        let pan = UIPanGestureRecognizer(target: self, action: action)
        pan.name = id
        pan.cancelsTouchesInView = true
        pan.delaysTouchesBegan = false
        pan.delegate = self
        button.addGestureRecognizer(pan)
    }

    private func handleHandleTap(axis: MarkdownTableReorderAxis) {
        guard let table,
              let geometry,
              let address = selectedAddress() else { return }
        let index = axis == .row ? address.row : address.column
        if let selection = bandSelection,
           selection.axis == axis,
           selection.range.contains(index) {
            let menuAddress: MarkdownTableCellAddress
            switch axis {
            case .row:
                menuAddress = MarkdownTableCellAddress(
                    row: selection.range.lowerBound,
                    column: address.column
                )
            case .column:
                menuAddress = MarkdownTableCellAddress(
                    row: address.row,
                    column: selection.range.lowerBound
                )
            }
            presentEditMenu(
                axis == .row
                    ? rowMenu(table: table, address: menuAddress, range: selection.range)
                    : columnMenu(table: table, address: menuAddress, range: selection.range),
                from: axis == .row ? rowHandle.frame : columnHandle.frame
            )
            return
        }

        editMenuInteraction.dismissMenu()
        bandSelection = BandSelection(axis: axis, range: index...index)
        activeAddress = address
        target?.bandSelectionStateDidChange()
        // A band is a structural selection, not a text selection. Give UIKit
        // one unambiguous selection owner by ending cell editing instead of
        // leaving a first responder whose caret is artificially hidden.
        cellFields.values.forEach { $0.resignFirstResponder() }
        UIView.animate(withDuration: 0.18,
                       delay: 0,
                       options: [.beginFromCurrentState, .curveEaseOut]) {
            self.updateHandles(table: table, geometry: geometry)
            self.drawGrid(geometry: geometry)
            self.layoutIfNeeded()
        }
        // One tap selects the band and offers its actions, as in Apple Notes.
        // A further tap on the selected handle shows the menu again.
        let menuAddress = axis == .row
            ? MarkdownTableCellAddress(row: index, column: address.column)
            : MarkdownTableCellAddress(row: address.row, column: index)
        presentEditMenu(
            axis == .row
                ? rowMenu(table: table, address: menuAddress, range: index...index)
                : columnMenu(table: table, address: menuAddress, range: index...index),
            from: axis == .row ? rowHandle.frame : columnHandle.frame
        )
    }

    private func presentEditMenu(_ menu: UIMenu, from targetRect: CGRect) {
        pendingEditMenu = menu
        pendingEditMenuTargetRect = targetRect
        isEditMenuPresented = true
        isEditMenuDismissing = false
        documentGesturesEnabledBeforeMenu = competingDocumentGestures.filter(\.isEnabled)
        let configuration = UIEditMenuConfiguration(
            identifier: nil,
            sourcePoint: CGPoint(x: targetRect.midX, y: targetRect.midY)
        )
        // Keep the menu above the handle so it never covers the cells the
        // actions apply to. UIKit falls back when there is no room above.
        configuration.preferredArrowDirection = .down
        editMenuInteraction.presentEditMenu(with: configuration)
    }

    func editMenuInteraction(_ interaction: UIEditMenuInteraction,
                             menuFor configuration: UIEditMenuConfiguration,
                             suggestedActions: [UIMenuElement]) -> UIMenu? {
        pendingEditMenu
    }

    func editMenuInteraction(
        _ interaction: UIEditMenuInteraction,
        willDismissMenuFor configuration: UIEditMenuConfiguration,
        animator: any UIEditMenuInteractionAnimating
    ) {
        isEditMenuDismissing = true
        animator.addCompletion { [weak self] in
            self?.finishEditMenuDismissal()
        }
    }

    private func finishEditMenuDismissal() {
        pendingEditMenu = nil
        pendingEditMenuTargetRect = .zero
        isEditMenuPresented = false
        isEditMenuDismissing = false

        // UIEditMenuInteraction installs private text-selection gestures while
        // presented. When dismissal is triggered by entering a table cell,
        // those recognizers can remain disabled or terminal on the host text
        // view. Reset only the gestures that were enabled before presentation
        // so the next document tap can place a normal caret again.
        let gestures = documentGesturesEnabledBeforeMenu
        documentGesturesEnabledBeforeMenu = []
        for gesture in gestures where gesture.view != nil {
            gesture.isEnabled = false
            gesture.isEnabled = true
        }
        hostTextView?.isSelectable = true
    }

    func editMenuInteraction(_ interaction: UIEditMenuInteraction,
                             targetRectFor configuration: UIEditMenuConfiguration) -> CGRect {
        pendingEditMenuTargetRect
    }

    @objc private func handleSelectionStartDrag(_ gesture: UIPanGestureRecognizer) {
        updateSelectionGrip(gesture, isStart: true)
    }

    @objc private func handleSelectionEndDrag(_ gesture: UIPanGestureRecognizer) {
        updateSelectionGrip(gesture, isStart: false)
    }

    private func updateSelectionGrip(_ gesture: UIPanGestureRecognizer, isStart: Bool) {
        guard let geometry,
              var selection = bandSelection else { return }
        switch gesture.state {
        case .began:
            selectionBeforeGrip = selection
            selectionGripAnchor = isStart ? selection.range.upperBound : selection.range.lowerBound
            return
        case .cancelled, .failed:
            if let selectionBeforeGrip {
                bandSelection = selectionBeforeGrip
            }
            selectionGripAnchor = nil
            selectionBeforeGrip = nil
            setNeedsLayout()
            return
        default:
            break
        }
        let location = gesture.location(in: self)
        let candidate: Int
        switch selection.axis {
        case .row:
            candidate = MarkdownTableSelectionGripCandidate.row(
                at: location.y,
                isStart: isStart,
                rowRects: geometry.rowRects
            )
        case .column:
            let width = geometry.gridRect.width / CGFloat(max(1, geometry.columnCount))
            candidate = MarkdownTableSelectionGripCandidate.column(
                at: location.x,
                isStart: isStart,
                gridMinX: geometry.gridRect.minX,
                columnWidth: width,
                columnCount: geometry.columnCount
            )
        }
        let anchor = selectionGripAnchor
            ?? (isStart ? selection.range.upperBound : selection.range.lowerBound)
        selection.range = MarkdownTableBandSelectionRange.resolved(
            anchor: anchor,
            candidate: candidate
        )
        if selection.range != bandSelection?.range {
            bandSelection = selection
            setNeedsLayout()
        }
        if gesture.state == .ended {
            selectionGripAnchor = nil
            selectionBeforeGrip = nil
        }
    }

    @objc private func handleInteraction(
        _ gesture: MarkdownTableHandleGestureRecognizer
    ) {
        guard let axis = gesture.claimedAxis else { return }
        updateHandleInteraction(gesture, axis: axis)
    }

    private func updateHandleInteraction(_ gesture: MarkdownTableHandleGestureRecognizer,
                                         axis: MarkdownTableReorderAxis) {
        let location = gesture.location(in: self)
        switch gesture.state {
        case .began:
            suspendDocumentSelectionForHandleTouch()
            handleInteractionStart = location
            handleInteractionAxis = axis
            handleInteractionBecameDrag = false
            handleInteractionRejected = false
        case .changed:
            guard handleInteractionAxis == axis,
                  let start = handleInteractionStart else { return }
            let translation = CGPoint(
                x: location.x - start.x,
                y: location.y - start.y
            )
            if !handleInteractionBecameDrag && !handleInteractionRejected {
                let distance = hypot(translation.x, translation.y)
                guard distance >= 6 else { return }
                if MarkdownTableDragDirection.accepts(translation, for: axis) {
                    handleInteractionBecameDrag = true
                    updateDrag(
                        state: .began,
                        location: start,
                        translation: .zero,
                        axis: axis
                    )
                } else {
                    handleInteractionRejected = true
                    return
                }
            }
            if handleInteractionBecameDrag {
                updateDrag(
                    state: .changed,
                    location: location,
                    translation: translation,
                    axis: axis
                )
            }
        case .ended:
            if handleInteractionBecameDrag {
                let start = handleInteractionStart ?? location
                updateDrag(
                    state: .ended,
                    location: location,
                    translation: CGPoint(
                        x: location.x - start.x,
                        y: location.y - start.y
                    ),
                    axis: axis
                )
            } else if !handleInteractionRejected {
                handleHandleTap(axis: axis)
            }
            resetHandleInteraction()
            restoreDocumentSelectionAfterHandleTouch()
        case .cancelled, .failed:
            if handleInteractionBecameDrag {
                updateDrag(
                    state: gesture.state,
                    location: location,
                    translation: .zero,
                    axis: axis
                )
            }
            resetHandleInteraction()
            restoreDocumentSelectionAfterHandleTouch()
        default:
            break
        }
    }

    private func resetHandleInteraction() {
        handleInteractionStart = nil
        handleInteractionAxis = nil
        handleInteractionBecameDrag = false
        handleInteractionRejected = false
    }

    private func suspendDocumentSelectionForHandleTouch() {
        handleTouchGeneration += 1
        let enabled = competingDocumentGestures.filter(\.isEnabled)
        suspendedDocumentGestures.append(contentsOf: enabled)
        enabled.forEach { $0.isEnabled = false }
        if let hostTextView, hostTextViewWasSelectable == nil {
            hostTextViewWasSelectable = hostTextView.isSelectable
            // UIKit clears `isEditable` as a side effect of clearing
            // `isSelectable`, and does not set it back. Remember it so the
            // document accepts typing again after the handle touch.
            hostTextViewWasEditable = hostTextView.isEditable
            hostTextView.isSelectable = false
        }
    }

    private func restoreDocumentSelectionAfterHandleTouch() {
        let generation = handleTouchGeneration
        DispatchQueue.main.async { [weak self] in
            // A newer handle touch owns the suspended state; it restores it.
            guard let self, self.handleTouchGeneration == generation else { return }
            let gestures = self.suspendedDocumentGestures
            self.suspendedDocumentGestures = []
            gestures.forEach { $0.isEnabled = true }
            let textView = self.hostTextView
            if let wasSelectable = self.hostTextViewWasSelectable {
                textView?.isSelectable = wasSelectable
            }
            if let wasEditable = self.hostTextViewWasEditable,
               textView?.isEditable != wasEditable {
                textView?.isEditable = wasEditable
            }
            self.hostTextViewWasSelectable = nil
            self.hostTextViewWasEditable = nil
        }
    }

    private func handleAxis(at point: CGPoint) -> MarkdownTableReorderAxis? {
        let candidates: [(MarkdownTableReorderAxis, MarkdownTableHandleView)] = [
            (.row, rowHandle),
            (.column, columnHandle)
        ]
        return candidates
            .filter { _, handle in
                !handle.isHidden
                    && handle.alpha > 0.01
                    && handle.frame.contains(point)
            }
            .min { lhs, rhs in
                let lhsDistance = hypot(
                    point.x - lhs.1.frame.midX,
                    point.y - lhs.1.frame.midY
                )
                let rhsDistance = hypot(
                    point.x - rhs.1.frame.midX,
                    point.y - rhs.1.frame.midY
                )
                return lhsDistance < rhsDistance
            }?
            .0
    }

    private func updateDrag(state: UIGestureRecognizer.State,
                            location: CGPoint,
                            translation: CGPoint,
                            axis: MarkdownTableReorderAxis) {
        guard let table,
              let geometry,
              let address = selectedAddress() else {
            clearReorderPreview()
            return
        }
        let selectedIndex = axis == .row ? address.row : address.column
        let selectionBeforeDrag = bandSelection
        let dragSelection = MarkdownTableDragSelectionPolicy.resolve(
            axis: axis,
            selectedIndex: selectedIndex,
            selectedAxis: selectionBeforeDrag?.axis,
            selectedRange: selectionBeforeDrag?.range
        )
        let preservesSelection = dragSelection.preservesSelection
        let source = dragSelection.source
        switch state {
        case .began:
            editMenuInteraction.dismissMenu()
            reorderPreview = ReorderPreview(
                axis: axis,
                source: source,
                selectionBeforeDrag: selectionBeforeDrag,
                preservesSelection: preservesSelection,
                destination: source.lowerBound
            )
            beginDragVisuals(axis: axis, selection: source, geometry: geometry)
            setNeedsLayout()
        case .changed:
            let destination = reorderDestination(
                at: location,
                axis: axis,
                source: source,
                geometry: geometry
            )
            if reorderPreview?.destination != destination {
                reorderPreview?.destination = destination
                if let preview = reorderPreview {
                    UIView.animate(withDuration: 0.16,
                                   delay: 0,
                                   options: [.beginFromCurrentState, .curveEaseOut]) {
                        self.settleNeighborSnapshots(preview, geometry: geometry)
                    }
                }
            }
            updateDragSnapshot(translation: translation, axis: axis)
        case .ended:
            let preview = reorderPreview
            guard let preview else {
                endDragVisuals(animated: true)
                return
            }
            settleDrag(
                preview,
                table: table,
                address: address,
                geometry: geometry
            )
        case .cancelled, .failed:
            bandSelection = reorderPreview?.selectionBeforeDrag
            target?.bandSelectionStateDidChange()
            endDragVisuals(animated: true)
        default:
            break
        }
    }

    private func reorderDestination(at location: CGPoint,
                                    axis: MarkdownTableReorderAxis,
                                    source: ClosedRange<Int>,
                                    geometry: MarkdownTableOverlayGeometry) -> Int {
        let count = source.count
        switch axis {
        case .row:
            let lastStart = max(0, geometry.rowRects.count - count)
            let candidates = Array(0...lastStart)
            return candidates.min { lhs, rhs in
                let lhsEnd = min(geometry.rowRects.count - 1, lhs + count - 1)
                let rhsEnd = min(geometry.rowRects.count - 1, rhs + count - 1)
                let lhsMid = (geometry.rowRects[lhs].minY + geometry.rowRects[lhsEnd].maxY) / 2
                let rhsMid = (geometry.rowRects[rhs].minY + geometry.rowRects[rhsEnd].maxY) / 2
                return abs(lhsMid - location.y) < abs(rhsMid - location.y)
            } ?? source.lowerBound
        case .column:
            let width = geometry.gridRect.width / CGFloat(max(1, geometry.columnCount))
            let lastStart = max(0, geometry.columnCount - count)
            let proposed = Int(round(
                (location.x - geometry.gridRect.minX - CGFloat(count) * width / 2) / max(1, width)
            ))
            return min(max(0, proposed), lastStart)
        }
    }

    private func beginDragVisuals(axis: MarkdownTableReorderAxis,
                                  selection: ClosedRange<Int>,
                                  geometry: MarkdownTableOverlayGeometry) {
        guard let rect = selectionRect(
            for: BandSelection(axis: axis, range: selection),
            geometry: geometry
        ) else { return }

        let activeHandle = handle(for: axis)
        let handleFrame = activeHandle.frame
        let handleSnapshot = activeHandle.snapshotView(afterScreenUpdates: true)

        rowHandle.isHidden = true
        columnHandle.isHidden = true
        selectionStartGrip.isHidden = true
        selectionEndGrip.isHidden = true
        [rowHandle, columnHandle, selectionStartGrip, selectionEndGrip].forEach {
            $0.alpha = 0
        }
        selectionLayer.isHidden = true
        bandSelectionLayer.isHidden = true
        rowSelectionCapLayer.isHidden = true
        columnSelectionCapLayer.isHidden = true
        layoutIfNeeded()

        guard let snapshot = resizableSnapshotView(
            from: rect,
            afterScreenUpdates: true,
            withCapInsets: .zero
        ) else {
            selectionLayer.isHidden = false
            bandSelectionLayer.isHidden = false
            rowSelectionCapLayer.isHidden = false
            columnSelectionCapLayer.isHidden = false
            if let table {
                updateHandles(table: table, geometry: geometry)
            }
            [rowHandle, columnHandle, selectionStartGrip, selectionEndGrip].forEach {
                $0.alpha = 1
            }
            return
        }
        let containerFrame = rect.union(handleFrame)
        let container = UIView(frame: containerFrame)
        container.backgroundColor = .clear
        container.isUserInteractionEnabled = false
        snapshot.frame = rect.offsetBy(dx: -containerFrame.minX, dy: -containerFrame.minY)
        if let handleSnapshot {
            handleSnapshot.frame = handleFrame.offsetBy(
                dx: -containerFrame.minX,
                dy: -containerFrame.minY
            )
            container.addSubview(handleSnapshot)
        }
        container.addSubview(snapshot)
        if let handleSnapshot {
            container.bringSubviewToFront(handleSnapshot)
        }

        let bandCount = axis == .row ? geometry.rowRects.count : geometry.columnCount
        var neighbors: [Int: UIView] = [:]
        for index in 0..<bandCount where !selection.contains(index) {
            guard let rect = bandRect(for: index, axis: axis, geometry: geometry),
                  let neighbor = resizableSnapshotView(
                    from: rect,
                    afterScreenUpdates: true,
                    withCapInsets: .zero
                  ) else { continue }
            neighbor.frame = rect
            neighbors[index] = neighbor
        }

        surfaceLayer.isHidden = true
        headerLayer.isHidden = true
        gridLayer.isHidden = true
        cellFields.values.forEach { $0.alpha = 0 }
        neighbors.keys.sorted().forEach { index in
            if let neighbor = neighbors[index] {
                addSubview(neighbor)
            }
        }
        addSubview(container)
        dragNeighborSnapshots = neighbors
        dragContainer = container
        dragSnapshot = snapshot
        dragHandleSnapshot = handleSnapshot
        dragStartFrame = rect

        container.layer.shadowColor = UIColor.black.cgColor
        container.layer.shadowOpacity = 0.22
        container.layer.shadowRadius = 7
        container.layer.shadowOffset = CGSize(width: 0, height: 3)
        snapshot.layer.cornerRadius = 6
        let lift = liftTransform(for: axis)
        UIView.animate(withDuration: 0.14,
                       delay: 0,
                       options: [.beginFromCurrentState, .curveEaseOut]) {
            container.transform = lift
        }
    }

    private func updateDragSnapshot(translation: CGPoint,
                                    axis: MarkdownTableReorderAxis) {
        let primary = axis == .row
            ? CGAffineTransform(translationX: -5, y: translation.y)
            : CGAffineTransform(translationX: translation.x, y: -5)
        dragContainer?.transform = primary
    }

    private func liftTransform(for axis: MarkdownTableReorderAxis) -> CGAffineTransform {
        axis == .row
            ? CGAffineTransform(translationX: -5, y: 0)
            : CGAffineTransform(translationX: 0, y: -5)
    }

    private func handle(for axis: MarkdownTableReorderAxis) -> UIView {
        axis == .row ? rowHandle : columnHandle
    }

    private func bandRect(for index: Int,
                          axis: MarkdownTableReorderAxis,
                          geometry: MarkdownTableOverlayGeometry) -> CGRect? {
        switch axis {
        case .row:
            return geometry.rowRects[safe: index]
        case .column:
            guard geometry.columnCount > 0, index < geometry.columnCount else { return nil }
            let width = geometry.gridRect.width / CGFloat(geometry.columnCount)
            return CGRect(x: geometry.gridRect.minX + CGFloat(index) * width,
                          y: geometry.gridRect.minY,
                          width: width,
                          height: geometry.gridRect.height)
        }
    }

    private func settleNeighborSnapshots(_ preview: ReorderPreview,
                                         geometry: MarkdownTableOverlayGeometry) {
        guard let sourceRect = selectionRect(
            for: BandSelection(axis: preview.axis, range: preview.source),
            geometry: geometry
        ) else { return }
        let blockDistance = preview.axis == .row ? sourceRect.height : sourceRect.width
        for (index, snapshot) in dragNeighborSnapshots {
            let offset = MarkdownTableNeighborSnap.offset(
                for: index,
                source: preview.source,
                destination: preview.destination,
                sourceExtent: blockDistance
            )
            snapshot.transform = preview.axis == .row
                ? CGAffineTransform(translationX: 0, y: offset)
                : CGAffineTransform(translationX: offset, y: 0)
        }
    }

    private func settleDrag(_ preview: ReorderPreview,
                            table: MarkdownTable,
                            address: MarkdownTableCellAddress,
                            geometry: MarkdownTableOverlayGeometry) {
        let destinationRange = preview.destination...(preview.destination + preview.source.count - 1)
        let destinationRect = selectionRect(
            for: BandSelection(axis: preview.axis, range: destinationRange),
            geometry: geometry
        )
        let translation: CGAffineTransform
        if let destinationRect {
            translation = CGAffineTransform(
                translationX: destinationRect.minX - dragStartFrame.minX,
                y: destinationRect.minY - dragStartFrame.minY
            )
        } else {
            translation = .identity
        }

        UIView.animate(withDuration: 0.18,
                       delay: 0,
                       options: [.beginFromCurrentState, .curveEaseInOut]) {
            self.dragContainer?.transform = translation
            self.settleNeighborSnapshots(preview, geometry: geometry)
        } completion: { _ in
            let changed = preview.destination != preview.source.lowerBound
            self.bandSelection = preview.preservesSelection
                ? BandSelection(axis: preview.axis, range: destinationRange)
                : nil
            self.target?.bandSelectionStateDidChange()
            if changed {
                self.target?.reorder(
                    preview.axis,
                    range: preview.source,
                    table: table,
                    address: address,
                    destinationIndex: preview.destination,
                    selectedRangeAfterReorder: preview.preservesSelection
                        ? destinationRange
                        : nil
                )
            }
            self.finishDragVisuals()
        }
    }

    private func endDragVisuals(animated: Bool) {
        let changes = {
            self.dragContainer?.transform = .identity
            self.rowHandle.transform = .identity
            self.columnHandle.transform = .identity
            self.dragNeighborSnapshots.values.forEach { $0.transform = .identity }
        }
        let completion: (Bool) -> Void = { _ in self.finishDragVisuals() }
        if animated {
            UIView.animate(withDuration: 0.16,
                           delay: 0,
                           options: [.beginFromCurrentState, .curveEaseOut],
                           animations: changes,
                           completion: completion)
        } else {
            changes()
            completion(true)
        }
    }

    private func finishDragVisuals() {
        dragContainer?.removeFromSuperview()
        dragContainer = nil
        dragSnapshot = nil
        dragHandleSnapshot = nil
        dragNeighborSnapshots.values.forEach { $0.removeFromSuperview() }
        dragNeighborSnapshots.removeAll()
        rowHandle.transform = .identity
        columnHandle.transform = .identity
        [rowHandle, columnHandle, selectionStartGrip, selectionEndGrip].forEach {
            $0.alpha = 1
        }
        surfaceLayer.isHidden = false
        headerLayer.isHidden = false
        selectionLayer.isHidden = false
        gridLayer.isHidden = false
        bandSelectionLayer.isHidden = false
        rowSelectionCapLayer.isHidden = false
        columnSelectionCapLayer.isHidden = false
        for field in cellFields.values {
            field.alpha = 1
            field.transform = .identity
        }
        reorderPreview = nil
        if let table, let geometry {
            updateHandles(table: table, geometry: geometry)
            drawGrid(geometry: geometry)
        }
        setNeedsLayout()
    }

    private func clearReorderPreview() {
        guard reorderPreview != nil else { return }
        endDragVisuals(animated: false)
    }

    private func alignment(for alignment: MarkdownTableAlignment) -> NSTextAlignment {
        switch alignment {
        case .none, .left: return .left
        case .center: return .center
        case .right: return .right
        }
    }
}

private extension Collection {
    subscript(safe index: Index) -> Element? {
        indices.contains(index) ? self[index] : nil
    }
}

private extension Array where Element == String {
    func padded(to count: Int) -> [String] {
        self + Array(repeating: "", count: Swift.max(0, count - self.count))
    }
}

private extension Array where Element == MarkdownTableAlignment {
    func padded(to count: Int, fill: MarkdownTableAlignment) -> [MarkdownTableAlignment] {
        self + Array(repeating: fill, count: Swift.max(0, count - self.count))
    }
}
