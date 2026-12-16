import SwiftUI
import UniformTypeIdentifiers

/// The picker owns the draft for the duration of this folder session. Catalyst
/// can close a sheet from the window menu without asking its presentation
/// controller. A system dismissal must not discard a dirty editor.
@MainActor @Observable final class MarkdownFolderSession: Identifiable {
    let id = UUID()

    enum Step: Hashable {
        case directory([String])
        case file
    }

    let folder: MarkdownFolder
    private(set) var path: [Step] = []
    private(set) var draft: MarkdownSourceDraft?

    init(folder: MarkdownFolder) { self.folder = folder }

    func navigate(to steps: [Step]) {
        if path.last == .file, steps.last != .file, retainEditorIfNeeded() { return }
        path = steps
        if steps.last != .file { draft = nil }
    }

    /// A provider can complete after the user has already gone Back.
    /// Only advance from the directory which requested the operation.
    private var currentDirectory: [String]? {
        switch path.last {
        case .directory(let directory): directory
        case .file: nil
        case nil: []
        }
    }

    func enterCreatedFolder(_ components: [String]) {
        guard !components.isEmpty, draft == nil,
              currentDirectory == Array(components.dropLast()) else { return }
        path.append(.directory(components))
    }

    func open(_ document: MarkdownFolder.Document, created: Bool = false) {
        guard document.folderID == folder.id, currentDirectory == document.directory, draft == nil else { return }
        draft = MarkdownSourceDraft(document, focusOnOpen: created)
        path.append(.file)
    }

    func closeFile() {
        guard path.last == .file else { return }
        path.removeLast()
        draft = nil
    }

    /// A closing confirmation belongs to the current draft, including when
    /// a system escape has already taken down the enclosing sheet.
    func retainEditorIfNeeded() -> Bool {
        guard let draft else { return false }
        if draft.working { return true }
        guard draft.changed else { return false }
        draft.closing = true
        return true
    }
}

struct MarkdownFolderPicker: ViewModifier {
    @Binding var selecting: Bool
    let store: ItemStore
    let onOpen: (Item) -> Void
    @State private var session: MarkdownFolderSession?
    @State private var presented: MarkdownFolderSession?
    @State private var imported: UUID?
    @State private var error: String?

    func body(content: Content) -> some View {
        content
            .fileImporter(isPresented: $selecting, allowedContentTypes: [.folder],
                          allowsMultipleSelection: false) { result in
                do {
                    guard let url = try result.get().first else { return }
                    session = MarkdownFolderSession(folder: MarkdownFolder(url: url))
                    presented = session
                } catch { self.error = error.localizedDescription }
            }
            .sheet(item: $presented, onDismiss: finish) { current in
                MarkdownFolderBrowser(session: current, store: store) { id in
                    imported = id
                    presented = nil
                }
            }
            #if DEBUG
            .task {
                guard session == nil, ProcessInfo.processInfo.arguments.contains("--open-sample-folder") else { return }
                do {
                    if let sample = try await SampleData.sampleMarkdownFolder(arguments: ProcessInfo.processInfo.arguments),
                       !Task.isCancelled, session == nil {
                        session = MarkdownFolderSession(folder: sample)
                        presented = session
                    }
                } catch {
                    if !Task.isCancelled { self.error = error.localizedDescription }
                }
            }
            #endif
            .itemMutationErrorAlert($error, title: "Couldn’t Open Folder")
    }

    private func finish() {
        if session?.retainEditorIfNeeded() == true {
            presented = session
            return
        }
        session = nil
        defer { imported = nil }
        guard let imported, let item = store.item(imported), item.deletedAt == nil else { return }
        onOpen(item)
    }
}

struct MarkdownFolderBrowser: View {
    let session: MarkdownFolderSession
    let store: ItemStore
    let onImport: (UUID) -> Void

    var body: some View {
        NavigationStack(path: Binding(get: { session.path }, set: session.navigate)) {
            level([])
                .navigationDestination(for: MarkdownFolderSession.Step.self) { step in
                    switch step {
                    case .directory(let path): level(path)
                    case .file:
                        if let draft = session.draft {
                            MarkdownSourceEditor(folder: session.folder, draft: draft, store: store,
                                                 onClose: session.closeFile, onImport: onImport)
                        }
                    }
                }
        }
        .interactiveDismissDisabled(session.draft?.protected == true)
        #if targetEnvironment(macCatalyst)
        .frame(idealWidth: 700, idealHeight: 590)
        .presentationSizing(.fitted)
        #endif
    }

    private func level(_ path: [String]) -> some View {
        MarkdownDirectoryView(folder: session.folder, path: path, onOpen: session.open,
                              onCreatedFolder: session.enterCreatedFolder)
    }
}

private struct MarkdownDirectoryView: View {
    let folder: MarkdownFolder
    let path: [String]
    let onOpen: (MarkdownFolder.Document, Bool) -> Void
    let onCreatedFolder: ([String]) -> Void
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var phase

    @State private var entries: [MarkdownFolder.Entry]?
    @State private var query = ""
    @State private var refresh = UUID()
    @State private var namingFolder = false
    @State private var folderName = ""
    @State private var naming = false
    @State private var filename = ""
    @State private var opening = false
    @State private var error: String?
    @State private var failure: String?

    var body: some View {
        List {
            if let entries, !entries.isEmpty {
                let matches = entries.filter { query.isEmpty || $0.name.localizedStandardContains(query) }
                Section {
                    ForEach(matches) { row($0) }
                } footer: {
                    if !matches.isEmpty && query.isEmpty {
                        Text("Save updates the file here. To add it to your library, choose Import into Lists from the file’s menu.")
                    }
                }
                if matches.isEmpty {
                    ContentUnavailableView.search(text: query)
                        .listRowBackground(Color.clear)
                }
            }
        }
        .overlay { status }
        .navigationTitle(path.last ?? folder.url.lastPathComponent)
        .navigationBarTitleDisplayMode(.inline)
        .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always), prompt: "Search filenames")
        .toolbar {
            if path.isEmpty {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Close", systemImage: "xmark") { dismiss() }
                        .accessibilityIdentifier("markdown.folder.close")
                }
            }
            ToolbarItem(placement: .topBarTrailing) {
                Button("New Folder", systemImage: "folder.badge.plus") {
                    folderName = ""
                    namingFolder = true
                }
                .disabled(opening || failure != nil)
                .accessibilityIdentifier("markdown.folder.new.directory")
            }
            ToolbarItem(placement: .confirmationAction) {
                Button("New Markdown File", systemImage: "square.and.pencil") {
                    filename = ""
                    naming = true
                }
                .disabled(opening || failure != nil)
                .accessibilityIdentifier("markdown.folder.new")
            }
        }
        .alert("New Folder", isPresented: $namingFolder) {
            TextField("Folder name", text: $folderName)
                .autocorrectionDisabled()
                .accessibilityIdentifier("markdown.folder.directory.name")
            Button("Create") { createFolder() }
                .disabled((try? MarkdownFolder.folderName(folderName)) == nil)
                .accessibilityIdentifier("markdown.folder.directory.create")
            Button("Cancel", role: .cancel) {}
                .accessibilityIdentifier("markdown.folder.directory.cancel")
        } message: {
            Text("The folder will be created in \(path.last ?? folder.url.lastPathComponent).")
        }
        .alert("New Markdown File", isPresented: $naming) {
            TextField("File name", text: $filename)
                .autocorrectionDisabled()
                .accessibilityIdentifier("markdown.folder.name")
            Button("Create") { open(name: filename, creating: true) }
                .disabled((try? MarkdownFolder.filename(filename)) == nil)
                .accessibilityIdentifier("markdown.folder.create")
            Button("Cancel", role: .cancel) {}
                .accessibilityIdentifier("markdown.folder.cancel")
        } message: { Text("A .md extension is added automatically.") }
        .itemMutationErrorAlert($error, title: "Couldn’t Open Item")
        .task(id: refresh) { await reload() }
        .refreshable { await reload() }
        .onChange(of: phase) { _, next in if next == .active { refresh = UUID() } }
        .interactiveDismissDisabled(opening)
    }

    @ViewBuilder private var status: some View {
        if let failure {
            ContentUnavailableView {
                Label("Folder Unavailable", systemImage: "folder.badge.questionmark")
            } description: {
                Text(failure)
            } actions: {
                Button("Try Again") { refresh = UUID() }.accessibilityIdentifier("markdown.folder.retry")
            }
        } else if entries == nil || opening {
            ProgressView().padding().floatingSurface(in: .rect(cornerRadius: 18))
        } else if entries?.isEmpty == true {
            ContentUnavailableView("No Markdown Files", systemImage: "doc.plaintext",
                                   description: Text("Create a file here or add .md and .markdown files in another app."))
        }
    }

    @ViewBuilder private func row(_ entry: MarkdownFolder.Entry) -> some View {
        if entry.isDirectory {
            NavigationLink(value: MarkdownFolderSession.Step.directory(path + [entry.name])) { Label(entry.name, systemImage: "folder") }
                .disabled(opening)
                .accessibilityIdentifier("markdown.folder.directory")
        } else {
            Button { open(name: entry.name, creating: false) } label: {
                Label {
                    Text(entry.name).foregroundStyle(Color.primary)
                } icon: {
                    Image(systemName: "doc.plaintext").foregroundStyle(.tint)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(opening)
            .accessibilityIdentifier("markdown.folder.file")
        }
    }

    private func reload() async {
        do {
            let result = try await folder.contents(of: path)
            guard !Task.isCancelled else { return }
            failure = nil
            entries = result
        } catch {
            guard !Task.isCancelled else { return }
            entries = nil
            failure = error.localizedDescription
        }
    }

    private func createFolder() {
        guard !opening else { return }
        let name = folderName
        opening = true
        Task {
            defer { opening = false; refresh = UUID() }
            do {
                let created = try await folder.createFolder(in: path, proposedName: name)
                query = ""
                onCreatedFolder(created)
            } catch {
                self.error = error.localizedDescription
            }
        }
    }

    private func open(name: String, creating: Bool) {
        guard !opening else { return }
        opening = true
        Task {
            defer { opening = false }
            do {
                let file: MarkdownFolder.Document
                if creating {
                    file = try await folder.create(in: path, proposedName: name, bytes: Data())
                    query = ""
                } else {
                    file = try await folder.read(in: path, name: name)
                }
                onOpen(file, creating)
            } catch {
                self.error = error.localizedDescription
                refresh = UUID()
            }
        }
    }
}
