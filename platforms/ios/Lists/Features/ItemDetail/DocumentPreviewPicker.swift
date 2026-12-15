import SwiftUI

struct DocumentPreviewPicker: View {
    let currentID: UUID
    let items: [Item]
    let lists: [ItemList]
    let choose: (DocumentPreviewTarget) -> Void

    @State private var showLists = false
    @State private var query = ""
    @State private var selectingView: ItemList?

    var body: some View {
        if let selectingView {
            viewChoices(selectingView)
        } else {
            Picker("Preview", selection: $showLists) {
                Text("Items").tag(false).accessibilityIdentifier("document.preview.items")
                Text("Lists").tag(true).accessibilityIdentifier("document.preview.lists")
            }
            .pickerStyle(.segmented)
            .accessibilityIdentifier("document.preview.kind")
            .onChange(of: showLists) { query = "" }

            HStack {
                Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                TextField(showLists ? "Search lists and views" : "Search items", text: $query)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .accessibilityIdentifier("document.preview.search")
            }
            .padding(.horizontal, 14)
            .frame(minHeight: 44)
            .background(Color(.secondarySystemFill), in: Capsule())

            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    if showLists { listChoices } else { itemChoices }
                }
            }
            #if !os(visionOS)
            .scrollDismissesKeyboard(.immediately)
            #endif
        }
    }

    private var names: [String: ItemList] {
        Dictionary(lists.filter { $0.deletedAt == nil }.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
    }

    private func path(_ list: ItemList, byID: [String: ItemList], includingList: Bool) -> String {
        var visited: Set<String> = [list.id]
        var current = list.parentId
        var result = includingList ? [list.name] : []
        while let id = current, visited.insert(id).inserted, let parent = byID[id] {
            result.append(parent.name)
            current = parent.parentId
        }
        return result.reversed().joined(separator: " › ")
    }

    private var itemChoices: some View {
        let byID = names
        let search = query.trimmingCharacters(in: .whitespacesAndNewlines)
        let choices = items.filter { item in
            item.id != currentID && item.deletedAt == nil && byID[item.listId] != nil
                && (search.isEmpty || item.title.localizedCaseInsensitiveContains(search))
        }.sorted { a, b in
            if a.modifiedAt != b.modifiedAt { return a.modifiedAt > b.modifiedAt }
            return a.id.uuidString < b.id.uuidString
        }
        return Group {
            if choices.isEmpty { empty }
            ForEach(choices) { item in
                if let list = byID[item.listId] {
                    let symbol = item.type == .note ? "doc.text" : item.type == .task ? "checklist" : "calendar"
                    choice(item.title.nilIfEmpty ?? "Untitled", detail: path(list, byID: byID, includingList: true),
                           symbol: symbol, color: list.color, id: "item." + item.id.uuidString.lowercased()) {
                        choose(.item(item.id))
                    }
                }
            }
        }
    }

    private var listChoices: some View {
        let byID = names
        let search = query.trimmingCharacters(in: .whitespacesAndNewlines)
        let choices = byID.values.filter { list in
            search.isEmpty || list.name.localizedCaseInsensitiveContains(search)
                || list.databaseViews.contains { $0.name.localizedCaseInsensitiveContains(search) }
        }.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        return Group {
            if choices.isEmpty { empty }
            ForEach(choices) { list in
                choice(list.name, detail: path(list, byID: byID, includingList: false),
                       symbol: "list.bullet", color: list.color, id: "list." + list.id.lowercased(),
                       drillsIn: !list.databaseViews.isEmpty) {
                    if list.databaseViews.isEmpty { choose(.list(.init(id: list.id, viewID: nil))) }
                    else { selectingView = list }
                }
            }
        }
    }

    private var empty: some View {
        Group {
            if query.isEmpty {
                ContentUnavailableView("Nothing to Preview", systemImage: "doc.text")
            } else { ContentUnavailableView.search(text: query) }
        }
    }

    private func viewChoices(_ list: ItemList) -> some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 0) {
                Button { selectingView = nil } label: {
                    Label("Back to lists", systemImage: "chevron.backward").frame(minHeight: 44)
                }
                .accessibilityIdentifier("document.preview.back")
                choice(list.name, detail: "All", symbol: "list.bullet", color: list.color, id: "all") {
                    choose(.list(.init(id: list.id, viewID: nil)))
                }
                ForEach(list.databaseViews) { view in
                    let symbol = ListViewPreferences.ViewMode(rawValue: view.layout)?.systemImage ?? "tablecells"
                    choice(view.name, detail: list.name, symbol: symbol, color: list.color,
                           id: "view." + view.id.uuidString.lowercased()) {
                        choose(.list(.init(id: list.id, viewID: view.id)))
                    }
                }
            }
        }
    }

    private func choice(_ title: String, detail: String, symbol: String, color: ItemList.ListColor,
                        id: String, drillsIn: Bool = false, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 12) {
                Image(systemName: symbol).foregroundStyle(ListsTokens.listColor(color))
                    .frame(width: 28).accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(.body).lineLimit(2)
                    if !detail.isEmpty { Text(detail).font(.footnote).foregroundStyle(.secondary).lineLimit(2) }
                }
                Spacer()
                if drillsIn { Image(systemName: "chevron.forward").foregroundStyle(.tertiary) }
            }
            .multilineTextAlignment(.leading)
            .padding(.vertical, 10).frame(minHeight: 50)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("document.preview." + id)
        .overlay(alignment: .bottom) { Divider().padding(.leading, 40) }
    }
}

struct LinkedCompletionNotice: View {
    let change: ItemCompletionChange
    let undo: () -> Void
    let dismiss: () -> Void
    @Environment(\.accessibilityVoiceOverEnabled) private var voiceOver

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: change.wasDone ? "circle" : "checkmark.circle.fill")
                .foregroundStyle(ListsTokens.accent)
                .accessibilityLabel(change.wasDone ? "Reopened" : "Completed")
            Text(change.title).lineLimit(1)
            Spacer(minLength: 0)
            Button("Undo", action: undo)
                .fontWeight(.semibold)
                .foregroundStyle(ListsTokens.accent)
                .frame(minHeight: 44)
                .accessibilityIdentifier("document.preview.undo")
            Button("Dismiss", systemImage: "xmark", action: dismiss)
                .labelStyle(.iconOnly)
                .foregroundStyle(.secondary)
                .frame(width: 44, height: 44)
                .accessibilityIdentifier("document.preview.dismiss")
        }
        .font(.subheadline)
        .padding(.leading, 16).padding(.trailing, 4).padding(.vertical, 3)
        .floatingSurface(in: RoundedRectangle(cornerRadius: 24))
        .padding(.horizontal).padding(.bottom, 4)
        .task(id: change.id) {
            guard !voiceOver else { return }
            do { try await Task.sleep(for: .seconds(9)) } catch { return }
            dismiss()
        }
    }
}
