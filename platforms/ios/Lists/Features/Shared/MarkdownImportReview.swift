import SwiftUI

struct MarkdownImportReview: View {
    struct Request: Identifiable {
        let file: PortableMarkdown.File
        let match: PortableMarkdown.Match
        var id: UUID { file.id }

        var update: PortableMarkdown.Update? {
            if case .update(let update) = match { return update }
            return nil
        }
    }

    let request: Request
    let store: ItemStore
    let onSaved: (UUID) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var addingCopy = false
    @State private var listID = ItemList.inboxId
    @State private var saving = false
    @State private var error: String?

    private var file: PortableMarkdown.File { request.file }
    private var update: PortableMarkdown.Update? { addingCopy ? nil : request.update }
    private var lists: [ItemList] { store.lists.filter { $0.deletedAt == nil }.sorted { $0.position < $1.position } }
    private var destination: ItemList? { lists.first { $0.id == listID } }
    private var originalList: ItemList? { lists.first { $0.id == update?.original.listId } }

    var body: some View {
        NavigationStack {
            Form {
                if request.update != nil {
                    Picker("Import as", selection: $addingCopy) {
                        Text("Update Original").tag(false)
                        Text("Add Copy").tag(true)
                    }
                    .pickerStyle(.segmented)
                    .listRowInsets(EdgeInsets())
                    .listRowBackground(Color.clear)
                    .accessibilityIdentifier("markdown.import.action")
                }
                preview
                if let update {
                    original(update)
                } else {
                    addDestination
                }
                properties
            }
            .disabled(saving)
            .listSectionSpacing(.compact)
            .navigationTitle("Import Markdown")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(role: .cancel) { dismiss() }
                        .accessibilityIdentifier("markdown.import.cancel")
                        .disabled(saving)
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(update == nil ? "Add" : "Update", action: save)
                        .accessibilityIdentifier("markdown.import.confirm")
                        .disabled(saving || (update == nil ? destination == nil : originalList == nil))
                }
            }
            .interactiveDismissDisabled(saving)
            .itemMutationErrorAlert($error, title: "Couldn’t Import Markdown")
        }
    }

    private var preview: some View {
        Section {
            VStack(alignment: .leading, spacing: 6) {
                Label {
                    Text(file.item.title.isEmpty ? "Untitled" : file.item.title).font(.headline)
                } icon: {
                    Image(systemName: file.item.type.documentGlyph).foregroundStyle(.secondary)
                }
                Text("\(file.item.type.documentDisplayName) · \(file.name)")
                    .font(.subheadline).foregroundStyle(.secondary).lineLimit(2)
            }
            .padding(.vertical, 4)
            if !file.item.body.isEmpty || update?.original.body.isEmpty == false {
                NavigationLink {
                    MarkdownImportText(file: file, original: update?.original)
                } label: {
                    VStack(alignment: .leading, spacing: 6) {
                        Text(update?.changes.contains("Text") == true ? "Compare Text" : "Preview Text")
                        if file.item.body.isEmpty {
                            Text("Empty").foregroundStyle(.secondary)
                        } else {
                            Text(verbatim: String(file.item.body.prefix(500)))
                                .font(.subheadline.monospaced()).foregroundStyle(.secondary).lineLimit(4)
                        }
                    }
                    .padding(.vertical, 4)
                }
                .accessibilityIdentifier("markdown.import.preview")
            }
        } footer: {
            switch request.match {
            case .copyOnly(let reason): Text(reason)
            case .unchanged: Text("The original already matches this file. Adding it will create a separate copy.")
            case .new where file.content == .preservedHeader:
                Text("Lists couldn’t use all of the file’s details. The complete source will be kept as a note.")
            default: EmptyView()
            }
        }
    }

    private func original(_ update: PortableMarkdown.Update) -> some View {
        Section {
            LabeledContent("Original", value: update.original.title)
            LabeledContent("List", value: originalList?.name ?? "Unavailable")
            LabeledContent("Changes", value: update.changes.formatted())
        } footer: {
            Text("You can recover the previous text and details in Recently Deleted. That copy has no alerts.")
        }
    }

    private var addDestination: some View {
        Section {
            DetailFormListMenuRow(lists: lists, selectedListId: listID, selectedList: destination) { listID = $0.id }
                .accessibilityIdentifier("markdown.import.list")
        } footer: {
            if file.originalID != nil {
                Text("Copies keep dates and properties. They start without a parent, completion history, repeats, alerts or account connections.")
            }
        }
    }

    @ViewBuilder private var properties: some View {
        let item = file.preview
        if item.due != nil || !item.tags.isEmpty || item.flagged || item.priority != .none || !item.customProperties.isEmpty {
            Section("Details") {
                if let schedule = ScheduleSummary(item) {
                    LabeledContent("Date", value: schedule.date)
                }
                if !item.tags.isEmpty { LabeledContent("Tags", value: item.tags.formatted()) }
                if item.flagged { Label("Flagged", systemImage: "flag.fill").foregroundStyle(.orange) }
                if item.priority != .none { LabeledContent("Priority", value: item.priority.rawValue.capitalized) }
                ForEach(item.customProperties) { property in
                    LabeledContent(property.name, value: display(property))
                }
            }
        }
    }

    private func display(_ property: ItemCustomProperty) -> String {
        guard !property.value.isEmpty else { return "Empty" }
        guard let type = property.fieldType.flatMap(DatabaseField.Kind.init(rawValue:)) else { return property.value }
        let field = DatabaseField(name: property.name, kind: type, options: property.fieldOptions ?? [])
        return DatabaseSchema.display(property.value, field: field)
    }

    private func save() {
        guard !saving else { return }
        saving = true
        Task {
            do {
                let id: UUID
                if let update {
                    try await store.applyMarkdownUpdate(update)
                    id = update.original.id
                } else {
                    guard let destination else { throw ItemStore.MutationConflictError.inactiveDestinationList }
                    let copy = file.copy(into: destination.id)
                    try await store.add(copy)
                    id = copy.id
                }
                onSaved(id)
                dismiss()
            } catch {
                self.error = error.localizedDescription
                saving = false
            }
        }
    }
}

private struct MarkdownImportText: View {
    let file: PortableMarkdown.File
    let original: Item?
    @State private var showOriginal = false

    var body: some View {
        let compare = original.map { !$0.body.utf8.elementsEqual(file.item.body.utf8) } ?? false
        VStack(spacing: 0) {
            if compare {
                Picker("Show", selection: $showOriginal) {
                    Text("Original").tag(true)
                    Text("From File").tag(false)
                }
                .pickerStyle(.segmented)
                .padding()
                .accessibilityIdentifier("markdown.import.version")
            }
            SourceText(text: showOriginal ? original?.body ?? "" : file.item.body)
                .id(showOriginal)
        }
        .navigationTitle(compare ? "Compare Text" : "Preview Text")
        .navigationBarTitleDisplayMode(.inline)
    }

    /// Display untrusted input as selectable source, without attempting
    /// to resolve live links, attachments or property references.
    private struct SourceText: UIViewRepresentable {
        let text: String
        func makeUIView(context: Context) -> UITextView {
            let view = UITextView()
            view.text = text
            view.isEditable = false
            view.font = UIFontMetrics.default.scaledFont(for: .monospacedSystemFont(ofSize: 15, weight: .regular))
            view.adjustsFontForContentSizeCategory = true
            view.textContainerInset = .init(top: 12, left: 12, bottom: 12, right: 12)
            view.accessibilityIdentifier = "markdown.import.source"
            return view
        }
        func updateUIView(_ uiView: UITextView, context: Context) {}
    }
}
