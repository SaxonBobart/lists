#if os(iOS) && !targetEnvironment(macCatalyst)
import SwiftUI

/// Present on one active window and wait for the current draft to finish.
struct TelevisionPresentation: ViewModifier {
    let store: ItemStore
    let enabled: Bool
    private let sharing = TelevisionSharing.shared
    @Environment(\.scenePhase) private var phase
    @Environment(LibraryOpenings.self) private var openings: LibraryOpenings?
    @State private var presented: TelevisionSharing.Request?
    @State private var claim: UUID?

    func body(content: Content) -> some View {
        content
            .background {
                if enabled, phase == .active, store.isLoaded, openings?.pending == nil, openings?.notice == nil,
                   claim == nil, !sharing.claimed, let request = sharing.request {
                    WhenFrontmost(waitForTextInput: true) {
                        guard sharing.claim(request.id) else { return }
                        claim = request.id
                        presented = request
                    }.id(request.id)
                }
            }
            .sheet(item: $presented, onDismiss: end) { request in
                TelevisionShareSheet(store: store, sharing: sharing, request: request)
            }
            .onChange(of: sharing.request?.id) { _, id in
                if id != presented?.id { presented = nil }
            }
    }

    private func end() {
        if let claim { sharing.stop(claim) }
        claim = nil
    }
}

struct TelevisionShareSheet: View {
    let store: ItemStore
    let sharing: TelevisionSharing
    let request: TelevisionSharing.Request

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Label {
                        VStack(alignment: .leading, spacing: 4) {
                            Text("Apple TV").font(.headline)
                            Text(verbatim: request.code).font(.largeTitle.monospacedDigit())
                                .accessibilityLabel(Text(verbatim: request.code.map(String.init).joined(separator: " ")))
                        }
                    } icon: {
                        Image(systemName: "appletv").foregroundStyle(.secondary)
                    }
                    .padding(.vertical, 6)
                } footer: {
                    Text("Check the number on your TV, then choose a list to preview. Cancel if you didn’t make this request.")
                }
                Section("My Lists") {
                    ForEach(ListHierarchy.flattenedRows(in: store.lists, expanded: { _ in true })) { row in
                        NavigationLink(value: row.list.id) {
                            Label {
                                Text(row.list.name)
                            } icon: {
                                Image(systemName: row.list.icon).foregroundStyle(ListsTokens.listColor(row.list.color))
                            }
                            .padding(.leading, CGFloat(min(row.depth, 6)) * 14)
                        }
                        .accessibilityIdentifier("tv.choose.\(row.list.id.lowercased())")
                    }
                }
            }
            .navigationTitle("Show on TV")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel", systemImage: "xmark") { sharing.stop(request.id) }
                        .accessibilityIdentifier("tv.cancel")
                }
            }
            .navigationDestination(for: String.self) { id in
                if let list = store.lists.first(where: { $0.id == id && $0.deletedAt == nil }) {
                    TelevisionPreview(store: store, list: list, sharing: sharing, request: request)
                } else {
                    ContentUnavailableView("List Unavailable", systemImage: "list.bullet")
                }
            }
        }
        .privacySensitive()
    }
}

private struct TelevisionPreview: View {
    let store: ItemStore
    let list: ItemList
    let sharing: TelevisionSharing
    let request: TelevisionSharing.Request
    private struct Selection: Equatable {
        var filter: UUID?
        var includeNotes = false
    }
    @State private var selection: Selection
    @State private var preview: TelevisionList?
    @State private var hasNotes = false

    private var filters: [DatabaseView] { list.databaseViews.filter { !$0.filters.isEmpty } }

    init(store: ItemStore, list: ItemList, sharing: TelevisionSharing, request: TelevisionSharing.Request) {
        self.store = store
        self.list = list
        self.sharing = sharing
        self.request = request
        _selection = State(initialValue: Selection(filter: list.databaseViews.first { !$0.filters.isEmpty }?.id))
    }

    var body: some View {
        List {
            if let displayed = sharing.displayed {
                Section {
                    if sharing.confirmed {
                        Label("Showing on Apple TV", systemImage: "tv")
                    } else {
                        ProgressView("Waiting for Apple TV…")
                    }
                    Button("Stop Showing", role: .destructive) { sharing.stop(request.id) }
                        .accessibilityIdentifier("tv.stop")
                } footer: {
                    Text("Leaving Lists or closing this screen stops the display.")
                }
                rows(displayed)
            } else {
                Section {
                    if !filters.isEmpty {
                        Picker("Filter", selection: Binding(
                            get: { selection.filter },
                            set: { selection = Selection(filter: $0) }
                        )) {
                            ForEach(filters) { view in
                                Text(view.name).tag(Optional(view.id))
                                    .accessibilityIdentifier("tv.preview.filter.\(view.id.uuidString.lowercased())")
                            }
                            Text("All Open Items").tag(UUID?.none)
                                .accessibilityIdentifier("tv.preview.filter.all")
                        }
                        .accessibilityIdentifier("tv.preview.filter")
                    }
                    if hasNotes {
                        Toggle("Include Note Titles", isOn: $selection.includeNotes)
                            .accessibilityIdentifier("tv.include.notes")
                    }
                } footer: {
                    Text("Only the preview below will appear on TV \(request.code). Everyone in the room can see it.")
                }
                if let preview {
                    rows(preview)
                } else {
                    Text("Preview unavailable. Choose another filter or list.").foregroundStyle(.secondary)
                }
            }
        }
        .navigationTitle(sharing.displayed == nil ? "Preview" : "Apple TV")
        .navigationBarTitleDisplayMode(.inline)
        .navigationBarBackButtonHidden(sharing.displayed != nil)
        .toolbar {
            if sharing.displayed == nil {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Show") {
                        if let preview { sharing.show(preview, for: request) }
                    }
                    .disabled(preview?.valid != true)
                    .accessibilityIdentifier("tv.show")
                }
            }
        }
        .onChange(of: selection, initial: true) { _, choice in
            let items = store.items
            hasNotes = items.contains {
                $0.listId == list.id && $0.parentId == nil && $0.type == .note && $0.deletedAt == nil
            }
            preview = TelevisionListBuilder.preview(of: list, items: items, includeNotes: choice.includeNotes,
                                                    filterID: choice.filter)
        }
    }

    private func rows(_ snapshot: TelevisionList) -> some View {
        Section {
            if snapshot.rows.isEmpty {
                if hasNotes && !selection.includeNotes {
                    Text("No open tasks or events. Turn on Include Note Titles to preview notes.").foregroundStyle(.secondary)
                } else {
                    Text("No open items to show.").foregroundStyle(.secondary)
                }
            }
            ForEach(snapshot.rows) { row in
                Label {
                    VStack(alignment: .leading, spacing: 3) {
                        HStack {
                            Text(row.title)
                            if row.flagged {
                                Image(systemName: "flag.fill").foregroundStyle(.orange).accessibilityLabel("Flagged")
                            }
                        }
                        if let group = row.group { Text(group).font(.subheadline).foregroundStyle(.secondary) }
                        if let schedule = row.schedule {
                            Text(schedule).font(.subheadline).foregroundStyle(.secondary)
                        }
                    }
                } icon: {
                    Image(systemName: row.symbol).foregroundStyle(.secondary)
                }
                .accessibilityElement(children: .combine)
            }
        } header: {
            Text(snapshot.title).textCase(nil)
        } footer: {
            if snapshot.omitted > 0 { Text("\(snapshot.omitted) more items won’t be shown.") }
        }
    }
}
#endif
