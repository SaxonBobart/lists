import Foundation

/// Keep file bytes apart from the editor's text. TextKit uses LF internally.
/// Only end-of-line and an optional UTF-8 BOM are adapted for display. No
/// Markdown or frontmatter parser is involved in writing the original file.
struct MarkdownSource: Sendable {
    let bytes: Data
    let text: String
    private let endings: [Ending]
    private let hasBOM: Bool
    private static let bom: [UInt8] = [0xef, 0xbb, 0xbf]
    private enum Ending: UInt8, Sendable { case lf, crlf, cr }

    init(_ bytes: Data) throws {
        guard bytes.count <= PortableMarkdown.byteLimit else { throw PortableMarkdown.Failure.tooLarge }
        self.bytes = bytes
        hasBOM = bytes.starts(with: Self.bom)
        guard !bytes.contains(0), let raw = String(bytes: bytes.dropFirst(hasBOM ? 3 : 0), encoding: .utf8) else {
            throw PortableMarkdown.Failure.notText
        }
        guard raw.utf8.contains(13) else {
            text = raw
            endings = []
            return
        }
        var breaks: [Ending] = []
        var display = [UInt8]()
        display.reserveCapacity(bytes.count)
        var previousCR = false
        for byte in raw.utf8 {
            if byte == 10 && previousCR {
                breaks[breaks.endIndex - 1] = .crlf
            } else if byte == 13 {
                breaks.append(.cr)
                display.append(10)
            } else {
                if byte == 10 { breaks.append(.lf) }
                display.append(byte)
            }
            previousCR = byte == 13
        }
        text = String(decoding: display, as: UTF8.self)
        endings = breaks
    }

    func hasChanges(_ draft: String) -> Bool {
        !text.utf8.elementsEqual(draft.utf8)
    }

    func encoding(_ draft: String) throws -> Data {
        guard hasChanges(draft) else { return bytes }
        guard draft.utf8.count <= PortableMarkdown.byteLimit else { throw PortableMarkdown.Failure.tooLarge }
        guard !draft.utf8.contains(0) else { throw PortableMarkdown.Failure.notText }
        let input = draft.utf8.contains(13) ? try Self(Data(draft.utf8)).text : draft
        var result = Data()
        result.reserveCapacity(input.utf8.count)
        if hasBOM { result.append(contentsOf: Self.bom) }
        if let preferred = endings.first {
            // Keep the existing endings on either side of the changed
            // range, even when pasting several new lines into a mixed file.
            let old = text.utf8, new = input.utf8
            var prefix = 0
            for (a, b) in zip(old, new) {
                guard a == b else { break }
                prefix += 1
            }
            let limit = min(old.count, new.count) - prefix
            var suffixSize = 0, suffixLines = 0
            for (a, b) in zip(old.reversed(), new.reversed()) {
                guard suffixSize < limit, a == b else { break }
                suffixSize += 1
                if b == 10 { suffixLines += 1 }
            }
            let suffixStart = new.count - suffixSize
            let oldEnd = endings.count - suffixLines
            var line = 0
            for (position, byte) in new.enumerated() {
                if position == suffixStart { line = oldEnd }
                guard byte == 10 else { result.append(byte); continue }
                let upper = position < suffixStart ? oldEnd : endings.count
                let ending = line < upper ? endings[line] : preferred
                if ending != .lf { result.append(13) }
                if ending != .cr { result.append(10) }
                line += 1
            }
        } else {
            result.append(contentsOf: input.utf8)
        }
        guard result.count <= PortableMarkdown.byteLimit else { throw PortableMarkdown.Failure.tooLarge }
        return result
    }
}
