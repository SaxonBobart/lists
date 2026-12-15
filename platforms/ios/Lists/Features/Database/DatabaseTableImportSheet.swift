import SwiftUI
import UniformTypeIdentifiers

/// A single entry point for files and pasted tables. The text view remains
/// literal, and no content is read from the clipboard on presentation.
struct DatabaseTableImportSheet: View {
    let store: ItemStore
    let onCreate: (ItemList) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var choosingFile = false
    @State private var reading = false
    @State private var confirmDiscard = false
    @State private var source = ""
    @State private var focus = MarkdownSourceTextView.Focus()
    @State private var error: String?
    @State private var review: TableImportDraft?
    @State private var reviewing = false

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Button("Choose File…", systemImage: "folder") {
                        focus.view?.resignFirstResponder()
                        choosingFile = true
                    }
                    .accessibilityIdentifier("table.import.file")
                } footer: {
                    Text("Choose a CSV, tab-separated text or Markdown table. Use the first row for column names.")
                }
                Section {
                    ZStack(alignment: .topLeading) {
                        MarkdownSourceTextView(text: $source, focus: focus, identifier: "table.import.source",
                                               label: "Table text", insets: .init(top: 8, left: 0, bottom: 8, right: 0))
                            .frame(minHeight: 168)
                        if source.isEmpty {
                            Text("Paste or type a table")
                                .foregroundStyle(.secondary)
                                .padding(.top, 8)
                                .padding(.leading, 5)
                                .allowsHitTesting(false)
                                .accessibilityHidden(true)
                        }
                    }
                    #if !targetEnvironment(macCatalyst)
                    if source.isEmpty {
                        PasteButton(payloadType: String.self) { strings in
                            guard strings.count == 1, let value = strings.first else {
                                error = "Paste one table at a time."
                                return
                            }
                            guard value.utf8.count <= DatabaseTableInput.maxBytes else {
                                error = DatabaseTableInput.tooLarge.localizedDescription
                                return
                            }
                            source = value
                        }
                        .accessibilityIdentifier("table.import.paste")
                    } else {
                        Button("Review Table", systemImage: "tablecells") { read() }
                            .accessibilityIdentifier("table.import.review")
                    }
                    #endif
                } header: {
                    Text("From Text")
                } footer: {
                    Text("Review the columns before creating a new list. Each row becomes a separate note.")
                }
            }
            .navigationTitle("New List from Table")
            .navigationBarTitleDisplayMode(.inline)
            #if targetEnvironment(macCatalyst)
            .safeAreaInset(edge: .bottom, spacing: 0) {
                // A covered navigation destination still registers keyboard shortcuts on Mac.
                if !reviewing {
                    TableSheetActions(reviewing: false, ready: !source.isEmpty, cancel: cancel, proceed: { read() })
                }
            }
            #else
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel", systemImage: "xmark", action: cancel)
                        .accessibilityIdentifier("table.import.cancel")
                }
                if !source.isEmpty {
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Review", systemImage: "chevron.forward") { read() }
                            .accessibilityIdentifier("table.import.next")
                    }
                }
            }
            #endif
            .disabled(reading)
            .confirmationDialog("Discard this table?", isPresented: $confirmDiscard, titleVisibility: .visible) {
                Button("Discard", role: .destructive) { dismiss() }
                    .accessibilityIdentifier("table.import.discard")
                Button("Keep Editing", role: .cancel) {}
                    .accessibilityIdentifier("table.import.keep")
            }
            .overlay { if reading { ProgressView("Reading Table…").padding().floatingSurface(in: .rect(cornerRadius: 20)) } }
            .fileImporter(isPresented: $choosingFile,
                          allowedContentTypes: [.commaSeparatedText, .tabSeparatedText, MarkdownExportDocument.contentType, .plainText],
                          allowsMultipleSelection: false) { result in
                do { if let file = try result.get().first { read(file) } }
                catch { self.error = error.localizedDescription }
            }
            .navigationDestination(isPresented: $reviewing) {
                if let review {
                    DatabaseTableReview(store: store, draft: review) { list in
                        onCreate(list)
                        dismiss()
                    }
                }
            }
            .itemMutationErrorAlert($error, title: "Couldn’t Read Table")
        }
        .interactiveDismissDisabled(reading || !source.isEmpty)
        #if targetEnvironment(macCatalyst)
        .frame(idealWidth: 520, idealHeight: 590)
        .presentationSizing(.fitted)
        #endif
    }

    private func cancel() {
        guard !reading, !reviewing else { return }
        if source.isEmpty { dismiss() }
        else { confirmDiscard = true }
    }

    private func read(_ file: URL? = nil) {
        guard !reading, !reviewing else { return }
        focus.finishComposition()
        focus.view?.resignFirstResponder()
        let text = source
        reading = true
        Task {
            defer { reading = false }
            do {
                if let file {
                    let table = try await DatabaseTableInput.readFile(at: file)
                    review = TableImportDraft(table: table, fileName: file.deletingPathExtension().lastPathComponent)
                } else {
                    let table = try await Self.parse(text)
                    review = TableImportDraft(table: table, revising: review)
                }
                reviewing = true
            } catch { self.error = error.localizedDescription }
        }
    }

    @concurrent private static func parse(_ source: String) async throws -> DatabaseTableInput {
        try DatabaseTableInput(source: source)
    }
}

/// Going back to fix a value should keep the mapping. Starting from
/// another file or changing the headings must never carry skipped columns
/// or data types over to a new table.
@MainActor @Observable
final class TableImportDraft {
    let table: DatabaseTableInput
    var selection: DatabaseTableInput.Selection
    private let fromFile: Bool

    init(table: DatabaseTableInput, fileName: String? = nil, revising previous: TableImportDraft? = nil) {
        self.table = table
        fromFile = fileName != nil
        if !fromFile, let previous, !previous.fromFile,
           previous.table.format == table.format, previous.table.headings == table.headings {
            selection = previous.selection
        } else {
            selection = table.selection(named: fileName ?? "")
        }
    }
}

struct DatabaseTableReview: View {
    let store: ItemStore
    @Bindable var draft: TableImportDraft
    let onCreate: (ItemList) -> Void
    @State private var creating = false
    @State private var error: String?
    @FocusState private var naming: Bool
    @Environment(\.dismiss) private var back

    private var table: DatabaseTableInput { draft.table }
    private var selection: DatabaseTableInput.Selection { draft.selection }

    private var name: String { selection.name.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var count: String { table.rows.count == 1 ? "1 note" : "\(table.rows.count.formatted()) notes" }

    var body: some View {
        Form {
            Section {
                TextField("List Name", text: $draft.selection.name)
                    .focused($naming)
                    .submitLabel(.done)
                    .accessibilityLabel("List Name")
                    .accessibilityIdentifier("table.review.name")
                Picker("Titles From", selection: $draft.selection.title) {
                    ForEach(table.headings.indices, id: \.self) { index in
                        Text(table.headings[index]).tag(index)
                            .accessibilityIdentifier("table.review.title.\(index)")
                    }
                }
                .accessibilityIdentifier("table.review.title")
            } footer: {
                if !name.isEmpty && store.lists.contains(where: {
                    $0.deletedAt == nil && $0.parentId == nil && DatabaseSchema.normalized($0.name) == DatabaseSchema.normalized(name)
                }) {
                    Text("You already have a list with this name. Creating another list will keep both.")
                }
            }
            if table.headings.count > 1 {
                Section {
                    ForEach(table.headings.indices, id: \.self) { index in
                        if index != selection.title { column(index) }
                    }
                } header: {
                    Text("Properties")
                } footer: {
                    Text("Text keeps values as written. Select turns the values into choices. Skip leaves the column out.")
                }
            }
            Section {
                ForEach(table.rows.indices, id: \.self) { index in
                    sample(index)
                }
            } header: {
                Text("\(table.format.rawValue) · \(count)")
            } footer: {
                Text("Each note gets its own Markdown file. Dates here are properties and won’t schedule alerts.")
            }
        }
        .navigationTitle("Review Table")
        .navigationBarTitleDisplayMode(.inline)
        #if targetEnvironment(macCatalyst)
        .navigationBarBackButtonHidden()
        .safeAreaInset(edge: .bottom, spacing: 0) {
            TableSheetActions(reviewing: true, ready: !name.isEmpty, cancel: { back() }, proceed: create)
        }
        #else
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button("Create List") { create() }
                    .disabled(name.isEmpty || creating)
                    .accessibilityIdentifier("table.review.create")
            }
        }
        .navigationBarBackButtonHidden(creating)
        #endif
        .interactiveDismissDisabled(creating || !name.isEmpty)
        .disabled(creating)
        .overlay { if creating { ProgressView("Creating List…").padding().floatingSurface(in: .rect(cornerRadius: 20)) } }
        .itemMutationErrorAlert($error, title: "Couldn’t Create List")
    }

    private func column(_ index: Int) -> some View {
        let kindLabel = selection.columns[index]?.label ?? "Skip"
        let example = table.rows.first(where: { !$0[index].isEmpty })?[index]
        return Picker(selection: $draft.selection.columns[index]) {
            ForEach(DatabaseField.Kind.allCases.filter { $0 != .multiSelect }) { kind in
                Label(kind.label, systemImage: kind.symbol).tag(Optional(kind))
                    .accessibilityIdentifier("table.review.column.\(index).\(kind.rawValue.lowercased())")
            }
            Label("Skip", systemImage: "minus.circle").tag(nil as DatabaseField.Kind?)
                .accessibilityIdentifier("table.review.column.\(index).skip")
        } label: {
            VStack(alignment: .leading, spacing: 2) {
                Text(table.propertyName(at: index))
                if let example {
                    Text(String(example.prefix(96))).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                }
            }
        }
        .accessibilityValue(kindLabel)
        .accessibilityIdentifier("table.review.column.\(index)")
    }

    private func sample(_ index: Int) -> some View {
        let row = table.rows[index]
        let title = row[selection.title]
        let detail = row.indices.compactMap { column in
            column != selection.title && selection.columns[column] != nil && !row[column].isEmpty ? row[column] : nil
        }.joined(separator: " · ")
        return VStack(alignment: .leading, spacing: 3) {
            if title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                Label("Item \(index + 1) needs a title", systemImage: "exclamationmark.circle").foregroundStyle(.red)
            } else { Text(title).lineLimit(2) }
            if !detail.isEmpty {
                Text(detail).font(.subheadline).foregroundStyle(.secondary).lineLimit(2)
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("table.review.item.\(index)")
    }

    private func create() {
        guard !name.isEmpty, !creating else { return }
        creating = true
        naming = false
        Task {
            do {
                let list = try await store.addTable(table, selection: selection)
                onCreate(list)
            } catch {
                creating = false
                self.error = error.localizedDescription
            }
        }
    }
}

#if targetEnvironment(macCatalyst)
/// Match the Mac capture sheet. A plain Return still inserts a new row.
private struct TableSheetActions: View {
    let reviewing: Bool
    let ready: Bool
    let cancel: () -> Void
    let proceed: () -> Void
    var body: some View {
        VStack(spacing: 0) {
            Divider()
            HStack(spacing: 10) {
                Spacer()
                Button(reviewing ? "Back" : "Cancel", action: cancel)
                    .keyboardShortcut(.cancelAction)
                    .accessibilityIdentifier(reviewing ? "table.review.back" : "table.import.cancel")
                Button(reviewing ? "Create List" : "Review Table", action: proceed)
                    .keyboardShortcut(.return, modifiers: .command)
                    .buttonStyle(.borderedProminent)
                    .tint(ListsTokens.accent)
                    .disabled(!ready)
                    .accessibilityIdentifier(reviewing ? "table.review.create" : "table.import.review")
            }
            .controlSize(.large)
            .padding(.horizontal, 20)
            .padding(.vertical, 14)
        }
        .background(.bar)
    }
}
#endif
