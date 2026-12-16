import SwiftUI

struct ListsCommands: Commands {
    let openings: LibraryOpenings

    #if targetEnvironment(macCatalyst)
    @FocusedValue(\.libraryMenuActions) private var library
    @FocusedValue(\.markdownFileCommands) private var markdownFile
    private var input: DocumentFocusBridge? { library?.input }
    private var canUseLibrary: Bool { library != nil && input == nil }
    #endif

    var body: some Commands {
        #if targetEnvironment(macCatalyst)
        SidebarCommands()
        CommandMenu("Format") {
            Section {
                Menu("Text Style") {
                    formatItem(.paragraph)
                    ForEach(1...6, id: \.self) { level in
                        formatItem(.heading(level))
                    }
                }
                .disabled(input?.formattingContext != .document)
                .accessibilityIdentifier("command.format.style")
                formatItem(.bold).keyboardShortcut("b")
                formatItem(.italic).keyboardShortcut("i")
                formatItem(.strikethrough)
                formatItem(.highlight)
                formatItem(.code)
            }
            Section {
                formatItem(.bullet)
                formatItem(.numbered)
                formatItem(.task).keyboardShortcut("l", modifiers: [.command, .shift])
                formatItem(.blockquote)
                formatItem(.outdent).keyboardShortcut("[")
                formatItem(.indent).keyboardShortcut("]")
            }
            Section {
                formatItem(.link)
                formatItem(.table)
                formatItem(.horizontalRule)
                formatItem(.codeBlock)
                Menu("More") {
                    formatItem(.wikilink)
                    formatItem(.footnote)
                    formatItem(.mathInline)
                    formatItem(.mathDisplay)
                    formatItem(.mermaid)
                }
                .accessibilityIdentifier("command.format.more")
            }
        }
        CommandGroup(replacing: .appSettings) {
            Button("Settings…") { library?.selection = .settings }
                .keyboardShortcut(",")
                .disabled(!canUseLibrary)
                .accessibilityIdentifier("command.library.settings")
        }
        CommandGroup(after: .importExport) {
            Button("Open Markdown Folder…") { library?.selection = .openMarkdownFolder }
                .keyboardShortcut("o", modifiers: [.shift, .command])
                .disabled(!canUseLibrary)
                .accessibilityIdentifier("command.markdown.folder")
            Button("Import Markdown…") { library?.selection = .importMarkdown }
                .keyboardShortcut("o")
                .disabled(!canUseLibrary)
                .accessibilityIdentifier("command.markdown.import")
            Button("New List from Table…") { library?.selection = .importTable }
                .disabled(!canUseLibrary)
                .accessibilityIdentifier("command.table.import")
        }
        #endif
        CommandGroup(replacing: .newItem) {
            Button("New Task", systemImage: "checkmark.circle") { openings.request(.capture(.task)) }
                .keyboardShortcut("n")
                .accessibilityIdentifier("command.new.task")
            Button("New Note", systemImage: "square.and.pencil") { openings.request(.capture(.note)) }
                .keyboardShortcut("n", modifiers: [.command, .shift])
                .accessibilityIdentifier("command.new.note")
            Button("New Event", systemImage: "calendar.badge.plus") { openings.request(.capture(.event)) }
                .keyboardShortcut("n", modifiers: [.command, .option])
                .accessibilityIdentifier("command.new.event")
            #if targetEnvironment(macCatalyst)
            Button("New List…", systemImage: "folder.badge.plus") { library?.selection = .newList }
                .keyboardShortcut("n", modifiers: [.control, .command])
                .disabled(!canUseLibrary)
                .accessibilityIdentifier("command.new.list")
            #endif
        }
        CommandMenu("Go") {
            #if targetEnvironment(macCatalyst)
            if let file = markdownFile {
                Button("Find in File…") { file.focus.find() }
                    .keyboardShortcut("f")
                    .accessibilityIdentifier("command.file.find")
                if let showContents = file.showContents {
                    Button("Contents…", action: showContents)
                        .keyboardShortcut("o", modifiers: [.command, .option])
                        .accessibilityIdentifier("command.file.contents")
                }
            } else {
                Button(library?.document != nil ? "Find in Document…" : "Search Lists…") {
                    library?.find()
                }
                .keyboardShortcut("f")
                .disabled(library == nil || library?.capture != nil)
                .accessibilityIdentifier("command.find")
            }
            Divider()
            #endif
            Button("Today", systemImage: "calendar.day.timeline.left") { openings.request(.page(.today)) }
                .keyboardShortcut("1")
                .accessibilityIdentifier("command.today")
            Button("Calendar", systemImage: "calendar") { openings.request(.page(.calendar)) }
                .keyboardShortcut("2")
                .accessibilityIdentifier("command.calendar")
            #if targetEnvironment(macCatalyst)
            Section {
                Button("Notes", systemImage: SmartList.notes.iconName) { library?.selection = .show(.notes) }
                    .keyboardShortcut("3")
                    .accessibilityIdentifier("command.notes")
                Button("Reminders", systemImage: SmartList.reminders.iconName) { library?.selection = .show(.reminders) }
                    .keyboardShortcut("4")
                    .accessibilityIdentifier("command.reminders")
            }
            .disabled(!canUseLibrary)
            #endif
        }
    }

    #if targetEnvironment(macCatalyst)
    private func formatItem(_ action: ToolbarAction) -> some View {
        Button(action.accessibilityLabel) { input?.applyMarkdown(action) }
            .disabled(input?.allowsMarkdown(action) != true)
            .accessibilityIdentifier("command." + action.accessibilityId.lowercased())
    }
    #endif
}

#if targetEnvironment(macCatalyst)
/// Keep the identity of the focused value stable while SwiftUI rebuilds
/// the library or editor. The owning destination consumes each command.
@MainActor
@Observable
final class MacMenuRequest {
    enum Selection: Equatable {
        case newList, importMarkdown, importTable, openMarkdownFolder, settings, find
        case show(SmartList)
    }

    var selection: Selection?
    private(set) var document: DocumentFocusBridge?
    private(set) var capture: DocumentFocusBridge?
    var input: DocumentFocusBridge? { capture ?? document }

    /// A sheet can disappear *after* the document it opened becomes visible.
    /// A delayed callback from one editor must never clear the next editor.
    func show(_ editor: DocumentFocusBridge, capture: Bool) {
        if capture { self.capture = editor }
        else { document = editor }
    }

    func hide(_ editor: DocumentFocusBridge) {
        if capture === editor { capture = nil }
        if document === editor { document = nil }
    }

    func find() {
        guard capture == nil else { return }
        if let document { document.menuFindRequest = UUID() }
        else { selection = .find }
    }
}

/// The folder and its nested preview have their own key windows on Mac.
/// Keep commands local to the visible file, including before the first click.
struct MacMarkdownFileCommands {
    let focus: MarkdownSourceTextView.Focus
    let showContents: (() -> Void)?
}

extension FocusedValues {
    @Entry var markdownFileCommands: MacMarkdownFileCommands?
    @Entry var libraryMenuActions: MacMenuRequest?
}

/// Share the menu target across a sheet-to-cover transition on the same
/// scene. UIKit may return keyboard focus to the presenting view in between.
struct MacEditorCommands: ViewModifier {
    let editor: DocumentFocusBridge
    let capture: Bool
    @Environment(MacMenuRequest.self) private var menu: MacMenuRequest?

    func body(content: Content) -> some View {
        content
            .focusedSceneValue(\.libraryMenuActions, menu)
            .onAppear { menu?.show(editor, capture: capture) }
            .onDisappear { menu?.hide(editor) }
    }
}
#endif
