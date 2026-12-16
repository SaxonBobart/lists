import SwiftUI

/// An index of the visible draft. Looking at Contents does not enumerate the
/// provider or read linked files. The disk is consulted only on a link tap.
struct MarkdownSourceIndex: Sendable {
    struct Link: Identifiable, Hashable, Sendable {
        let label: String
        let target: MarkdownFolder.Reference
        var id: MarkdownFolder.Reference { target }
    }

    let headings: [DocumentOutlineEntry]
    let links: [Link]

    @concurrent static func build(_ text: String, file: MarkdownFolder.Document) async -> Self {
        let body = (try? FrontmatterCodec.splitFrontmatter(text).body) ?? text
        let offset = text.utf16.count - body.utf16.count
        var seen = Set<MarkdownFolder.Reference>()
        var links = [Link]()
        let entries = DocumentMarkdownIndex.scan(title: file.name, body: body) { label, destination in
            guard let target = MarkdownFolder.resolve(destination, relativeTo: file),
                  seen.insert(target).inserted else { return }
            links.append(.init(label: label.isEmpty ? target.name : label, target: target))
        }
        let headings: [DocumentOutlineEntry] = entries.compactMap { entry in
            guard case .body(var range) = entry.target else { return nil }
            range.location += offset
            return DocumentOutlineEntry(id: "heading.\(range.location)", title: entry.title,
                                        level: entry.level, target: .body(range), anchor: entry.anchor)
        }
        return .init(headings: headings, links: links)
    }

    func heading(_ fragment: String) -> NSRange? {
        let match = headings.first { $0.anchor == fragment }
            ?? headings.first { $0.title.caseInsensitiveCompare(fragment) == .orderedSame }
        guard case .body(let range) = match?.target else { return nil }
        return range
    }
}

struct MarkdownSourceContents: View {
    let folder: MarkdownFolder
    let file: MarkdownFolder.Document
    let text: String
    let select: (NSRange) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var index: MarkdownSourceIndex?
    @State private var query = ""

    var body: some View {
        NavigationStack {
            Group {
                if let index {
                    if index.headings.isEmpty && index.links.isEmpty {
                        ContentUnavailableView("No Headings or Files", systemImage: "list.bullet",
                                               description: Text("Add a Markdown heading or link to another Markdown file in this folder."))
                    } else {
                        entries(index)
                    }
                } else { ProgressView() }
            }
            .navigationTitle("Contents")
            .navigationBarTitleDisplayMode(.inline)
            .navigationDestination(for: MarkdownSourceIndex.Link.self) { link in
                MarkdownFilePreview(folder: folder, link: link)
            }
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                        .accessibilityIdentifier("markdown.contents.done")
                }
            }
            .task {
                guard index == nil else { return }
                let result = await MarkdownSourceIndex.build(text, file: file)
                if !Task.isCancelled { index = result }
            }
        }
        #if targetEnvironment(macCatalyst)
        .frame(idealWidth: 580, idealHeight: 490)
        .presentationSizing(.fitted)
        #endif
    }

    private func entries(_ index: MarkdownSourceIndex) -> some View {
        let rows = DocumentOutlineRow.visible(index.headings, folded: [])
            .filter { query.isEmpty || $0.entry.title.localizedStandardContains(query) }
        let links = index.links.filter {
            query.isEmpty || $0.label.localizedStandardContains(query) || $0.target.displayPath.localizedStandardContains(query)
        }
        return List {
            if !rows.isEmpty {
                Section("Headings") {
                    ForEach(rows) { row in
                        Button {
                            if case .body(let range) = row.entry.target {
                                select(range)
                                dismiss()
                            }
                        } label: {
                            Text(row.entry.title.isEmpty ? "Untitled Heading" : row.entry.title)
                                .fontWeight(row.hasChildren ? .semibold : .regular)
                                .foregroundStyle(.primary)
                                .padding(.leading, CGFloat(row.depth) * 12)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityValue("Heading level \(row.entry.level)")
                        .accessibilityIdentifier("markdown.contents.\(row.id)")
                    }
                }
            }
            if !links.isEmpty {
                Section {
                    ForEach(Array(links.enumerated()), id: \.element.id) { position, link in
                        NavigationLink(value: link) {
                            Label {
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(link.label).lineLimit(2)
                                    Text(link.target.displayPath).foregroundStyle(.secondary).font(.caption).lineLimit(2)
                                }
                            } icon: { Image(systemName: "doc.plaintext") }
                        }
                        .accessibilityIdentifier("markdown.contents.file.\(position)")
                    }
                } header: {
                    Text("Linked Files")
                } footer: {
                    Text("Preview a Markdown file inside \(folder.url.lastPathComponent) without leaving your draft.")
                }
            }
        }
        .searchable(text: $query, prompt: "Find a heading or file")
        .overlay {
            if rows.isEmpty && links.isEmpty { ContentUnavailableView.search(text: query) }
        }
    }
}

/// A preview is intentionally one level deep. Returning to the outline never
/// discards the original selection or saves the source draft.
struct MarkdownFilePreview: View {
    let folder: MarkdownFolder
    let link: MarkdownSourceIndex.Link
    @State private var document: MarkdownFolder.Document?
    @State private var heading: NSRange?
    @State private var error: String?
    @State private var focus = MarkdownSourceTextView.Focus()

    var body: some View {
        Group {
            if let document {
                VStack(spacing: 0) {
                    Label(link.target.fragment != nil && heading == nil ? "Read Only · Heading Not Found" : "Read Only",
                          systemImage: "eye")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .padding(.vertical, 8)
                    MarkdownSourceTextView(text: .constant(document.source.text), focus: focus, readOnly: true,
                                           identifier: "markdown.preview.text", label: "File preview")
                        #if targetEnvironment(macCatalyst)
                        .focusedSceneValue(\.markdownFileCommands, MacMarkdownFileCommands(focus: focus, showContents: nil))
                        #endif
                        .background {
                            MarkdownSourceActivation(request: .preview(heading), focus: focus).allowsHitTesting(false)
                        }
                }
            } else if let error {
                ContentUnavailableView("File Unavailable", systemImage: "doc.questionmark", description: Text(error))
            } else { ProgressView() }
        }
        .navigationTitle(link.target.name)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button("Find", systemImage: "magnifyingglass") { focus.find() }
                    #if !targetEnvironment(macCatalyst)
                    .keyboardShortcut("f")
                    #endif
                    .disabled(document == nil)
                    .accessibilityIdentifier("markdown.preview.find")
            }
        }
        .task {
            guard document == nil else { return }
            do {
                let related = try await folder.read(in: link.target.directory, name: link.target.name)
                if let fragment = link.target.fragment {
                    let contents = await MarkdownSourceIndex.build(related.source.text, file: related)
                    heading = contents.heading(fragment)
                }
                if !Task.isCancelled { document = related }
            } catch {
                if !Task.isCancelled { self.error = error.localizedDescription }
            }
        }
    }
}
