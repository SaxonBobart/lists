import SwiftUI
import UniformTypeIdentifiers

extension DatabaseTableOutput.CSV: FileDocument {
    static var readableContentTypes: [UTType] { [.commaSeparatedText] }

    init(configuration: ReadConfiguration) throws {
        guard let data = configuration.file.regularFileContents else { throw CocoaError(.fileReadCorruptFile) }
        self.init(data: data, protectedCells: 0)
    }

    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        FileWrapper(regularFileWithContents: data)
    }
}

extension DatabaseTableOutput {
    func markdown() -> String {
        func line(_ cells: [String]) -> String {
            let values = cells.map { value in
                let text = value.replacingOccurrences(of: "\r\n", with: "\n")
                    .replacingOccurrences(of: "\r", with: "\n")
                    .replacingOccurrences(of: "\t", with: "    ")
                return MarkdownTableParser.escapeCellText(text)
            }
            return "| " + values.joined(separator: " | ") + " |"
        }
        var lines = [line(columns.map(\.name)), line(columns.map { $0.numeric ? "---:" : "---" })]
        for row in rows { lines.append(line(row)) }
        return lines.joined(separator: "\n")
    }
}

/// An action off the existing item count. Nothing is written to Files or
/// to the pasteboard until a person chooses a format.
struct DatabaseTableOutputMenu: View {
    let count: Int
    let groups: [DatabaseQuery.Group]
    let list: ItemList
    let view: DatabaseView
    let fields: [DatabaseField]
    let finishEditing: () -> Bool
    @Binding var error: String?

    private enum Format: Equatable, Sendable { case markdown, csv }
    private enum Output: Sendable { case markdown(String), csv(DatabaseTableOutput.CSV) }

    @State private var request: Format?
    @State private var copied: UUID?
    @State private var csv: DatabaseTableOutput.CSV?
    @State private var reviewing = false
    @State private var saving = false

    var body: some View {
        let caption = count == 1 ? "1 item" : "\(count.formatted()) items"
        Menu {
            Section("Visible columns and matching items") {
                Button("Copy as Markdown", systemImage: "doc.on.doc") { start(.markdown) }
                    .accessibilityIdentifier("database.table.copy.markdown")
                Button("Save CSV…", systemImage: "square.and.arrow.up") { start(.csv) }
                    .accessibilityIdentifier("database.table.save.csv")
            }
        } label: {
            HStack(spacing: 5) {
                if request != nil {
                    ProgressView().controlSize(.small)
                } else if copied != nil {
                    Image(systemName: "checkmark")
                    Text("Copied")
                } else {
                    Text(caption)
                    Image(systemName: "chevron.up.chevron.down").imageScale(.small)
                }
            }
            .font(.caption)
            .foregroundStyle(.secondary)
            .lineLimit(1)
            .frame(minHeight: ListsDensity.actionSize)
            .contentShape(.rect)
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .disabled(request != nil)
        .accessibilityLabel(copied == nil ? "Export table, \(caption)" : "Copied as Markdown")
        .accessibilityIdentifier("database.table.export")
        .task(id: request) {
            guard let request else { return }
            let result = await Self.render(request, groups: groups, list: list, view: view, fields: fields)
            guard !Task.isCancelled else { return }
            self.request = nil
            switch result {
            case .markdown(let text):
                UIPasteboard.general.items = [MarkdownCopyExporter.payload(for: text, format: .markdown).pasteboardItem]
                copied = UUID()
            case .csv(let document):
                csv = document
                if document.protectedCells > 0 { reviewing = true }
                else { saving = true }
            }
        }
        .task(id: copied) {
            guard copied != nil else { return }
            do { try await Task.sleep(for: .seconds(2)) } catch { return }
            copied = nil
        }
        .confirmationDialog("Keep formula-like values as text?", isPresented: $reviewing, titleVisibility: .visible) {
            Button("Save CSV") { saving = true }
                .accessibilityIdentifier("database.table.save.confirm")
            Button("Cancel", role: .cancel) { csv = nil }
                .accessibilityIdentifier("database.table.save.cancel")
        } message: {
            Text("Lists adds a leading apostrophe to text that spreadsheets could run as a formula. The original values stay in Lists.")
        }
        .fileExporter(isPresented: $saving, document: csv, contentTypes: [.commaSeparatedText],
                      defaultFilename: FileStore.sanitize(list.name + " - " + view.name)) { result in
            if case .failure(let failure) = result { error = failure.localizedDescription }
            csv = nil
        } onCancellation: {
            csv = nil
        }
    }

    private func start(_ format: Format) {
        guard finishEditing() else {
            error = "Finish the current edit and check any invalid values before exporting."
            return
        }
        copied = nil
        request = format
    }

    @concurrent private static func render(_ format: Format, groups: [DatabaseQuery.Group],
                                          list: ItemList, view: DatabaseView, fields: [DatabaseField]) async -> Output {
        let output = DatabaseTableOutput(groups: groups, list: list, view: view, fields: fields)
        return switch format {
        case .markdown: .markdown(output.markdown())
        case .csv: .csv(output.csv())
        }
    }
}
