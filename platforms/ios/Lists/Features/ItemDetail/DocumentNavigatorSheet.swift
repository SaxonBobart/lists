import SwiftUI

struct DocumentNavigatorSheet: View {
    let currentItemId: UUID
    let title: String
    let bodyText: String
    let items: [Item]
    let lists: [ItemList]
    let documentFileNames: [UUID: String]
    let onClose: () -> Void
    let onSelectOutline: (DocumentOutlineEntry) -> Void
    let onOpenLink: (DocumentLinkEntry) -> Void
    let onOpenBacklink: (DocumentBacklinkEntry) -> Void
    let onSelectFindResult: (DocumentFindResult) -> Void
    var parentItem: Item?
    var childItems: [Item] = []
    var onOpenRelative: ((UUID) -> Void)?
    var isInspector = false
    var findRequest: UUID?

    @State private var selectedTab: DocumentNavigatorTab = .outline
    @State private var findText = ""

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @State private var folded: Set<String> = []
    @State private var connections: DocumentConnections?
    @State private var outline: [DocumentOutlineEntry] = []

    private struct Revision: Equatable, Sendable {
        let title: String
        let body: String

        @concurrent func headings() async -> [DocumentOutlineEntry] {
            DocumentMarkdownIndex.outline(title: title, body: body)
        }
    }

    private var revision: Revision { Revision(title: title, body: bodyText) }
    @State private var indexedRevision: Revision?

    private var links: [DocumentLinkEntry] { connections?.links ?? [] }
    private var backlinks: [DocumentBacklinkEntry] { connections?.backlinks ?? [] }

    private struct FindRequest: Equatable, Sendable {
        let query: String
        let source: Revision
        let limit: Int

        @concurrent func matches() async -> [DocumentFindResult] {
            DocumentMarkdownIndex.find(query, title: source.title, body: source.body, limit: limit + 1)
        }
    }

    @FocusState private var searching: Bool
    @State private var found: [DocumentFindResult] = []
    @State private var searched: FindRequest?
    @State private var submitWhenReady: FindRequest?
    @State private var rowLimit = 80
    @State private var selectedHeading: String?

    private var search: FindRequest {
        FindRequest(query: findText.trimmingCharacters(in: .whitespacesAndNewlines), source: revision, limit: rowLimit)
    }

    private func excerpt(_ match: DocumentFindResult) -> Text {
        guard let highlight = match.highlight, let range = Range(highlight, in: match.excerpt) else {
            return Text(match.excerpt)
        }
        let prefix = String(match.excerpt[..<range.lowerBound])
        let hit = Text(String(match.excerpt[range])).bold()
        let suffix = String(match.excerpt[range.upperBound...])
        return Text("\(prefix)\(hit)\(suffix)")
    }

    var body: some View {
        presentation
            .onChange(of: findRequest, initial: true) { _, request in
                guard request != nil else { return }
                selectedTab = .find
                searching = true
            }
            .task(id: revision) {
                let current = revision
                // A side inspector can stay open while the user writes. Wait
                // for a pause before parsing. A newer draft cancels this task.
                if indexedRevision != nil {
                    do { try await Task.sleep(for: .milliseconds(200)) }
                    catch { return }
                }
                let headings = await current.headings()
                guard !Task.isCancelled else { return }
                outline = headings
                folded.formIntersection(headings.map(\.navigationKey))
                if let selectedHeading, !headings.contains(where: { $0.navigationKey == selectedHeading }) {
                    self.selectedHeading = nil
                }
                let retained = indexedRevision?.title == current.title ? connections?.backlinks : nil
                let result = await DocumentConnections.load(itemID: currentItemId, title: current.title, body: current.body,
                                                           items: items, lists: lists, fileNames: documentFileNames,
                                                           existingBacklinks: retained)
                guard !Task.isCancelled else { return }
                connections = result
                indexedRevision = current
            }
    }

    @ViewBuilder private var presentation: some View {
        if isInspector {
            VStack(spacing: 0) {
                HStack {
                    Text("Contents").font(.title2.bold()).accessibilityAddTraits(.isHeader)
                    Spacer()
                    Button("Hide Contents", systemImage: "xmark", action: onClose)
                        .labelStyle(.iconOnly)
                        #if os(visionOS)
                        .buttonStyle(.bordered)
                        #else
                        .buttonStyle(.glass)
                        #endif
                        .buttonBorderShape(.circle)
                        .controlSize(.large)
                        .accessibilityIdentifier("document.navigator.close")
                }
                .padding(.horizontal, ListsSpacing.s5)
                .padding(.top, ListsSpacing.s5)
                navigatorContent
            }
            // Only the backdrop extends under the document's transparent
            // keyboard accessory. Search and its results stay above it.
            .background { ListsTokens.Background.base.ignoresSafeArea() }
            .overlay {
                HStack(spacing: 0) { Divider(); Spacer(minLength: 0) }
                    .allowsHitTesting(false)
            }
        } else {
            NavigationStack {
                navigatorContent
                    .navigationTitle(title)
                    .navigationBarTitleDisplayMode(.inline)
                    .toolbar {
                        ToolbarItem(placement: .confirmationAction) {
                            Button("Done", systemImage: "checkmark", action: onClose)
                                .labelStyle(.iconOnly)
                                .tint(ListsTokens.accent)
                                .accessibilityIdentifier("document.navigator.close")
                        }
                    }
            }
            .presentationDetents([.large])
            .presentationDragIndicator(.hidden)
        }
    }

    private var navigatorContent: some View {
        VStack(spacing: 0) {
            tabBar
                .padding(.horizontal, ListsSpacing.s5)
                .padding(.top, ListsSpacing.s4)
                .padding(.bottom, ListsSpacing.s5)

            Group {
                switch selectedTab {
                case .outline:
                    outlineView
                case .links:
                    linksView
                case .find:
                    findView
                case .attachments:
                    attachmentsView
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .background(ListsTokens.Background.base)
    }

    private var tabBar: some View {
        HStack(spacing: 0) {
            ForEach(DocumentNavigatorTab.allCases.filter { UIDevice.current.userInterfaceIdiom != .phone || $0 != .attachments }) { tab in
                let count = tab.count(outline: outline.count + childItems.count + (parentItem == nil ? 0 : 1), links: links.count + backlinks.count)
                Button {
                    withAnimation(reduceMotion ? nil : .smooth) { selectedTab = tab }
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: tab.symbol)
                            .font(.title3.weight(.medium))
                        if count > 0 && !dynamicTypeSize.isAccessibilitySize {
                            Text(count > 99 ? "99+" : "\(count)")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }
                    }
                    .frame(maxWidth: .infinity, minHeight: 44)
                    .contentShape(Rectangle())
                    .background {
                        if selectedTab == tab { Capsule().fill(Color(.systemFill)) }
                    }
                }
                .buttonStyle(.plain)
                .accessibilityLabel(tab.accessibilityLabel)
                .accessibilityValue(count > 0 ? "\(count)" : "")
                .accessibilityAddTraits(selectedTab == tab ? .isSelected : [])
                .accessibilityIdentifier("document.navigator.\(tab.rawValue)")
            }
        }
        .padding(4)
        .background(.regularMaterial, in: Capsule())
    }

    /// The source can change during the short indexing delay. A heading
    /// tap must resolve against the current file, never a stale UTF-16 range.
    private func openHeading(_ entry: DocumentOutlineEntry) {
        if indexedRevision == revision || entry.target == .title {
            if isInspector { selectedHeading = entry.navigationKey }
            onSelectOutline(entry)
        } else if let latest = DocumentMarkdownIndex.outline(title: title, body: bodyText)
                    .first(where: { $0.anchor == entry.anchor && $0.title == entry.title }) {
            if isInspector { selectedHeading = latest.navigationKey }
            onSelectOutline(latest)
        }
    }

    private func relativeRow(_ item: Item, parent: Bool) -> some View {
        let title = item.title.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty ?? "Untitled"
        let icon: String = switch item.type {
        case .task: item.done ? "checkmark.circle.fill" : "circle"
        case .event: item.isComplete ? "checkmark.circle.fill" : "calendar"
        case .note: "doc.text"
        }
        return Button {
            onOpenRelative?(item.id)
        } label: {
            HStack(spacing: ListsSpacing.s3) {
                Image(systemName: parent ? "arrow.up.backward" : icon)
                    .frame(width: 22)
                    .foregroundStyle(ListsTokens.accent)
                Text(title)
                    .multilineTextAlignment(.leading)
                    .strikethrough(item.isComplete)
                    .foregroundStyle(ListsTokens.Foreground.primary)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
                Image(systemName: "chevron.forward")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(.tertiary)
            }
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(title)
        .accessibilityValue(item.isComplete ? "Completed" : "")
        .accessibilityHint(parent ? "Open parent document" : "Open sub-item")
        .accessibilityIdentifier("document.navigator.\(parent ? "parent" : "child").\(item.id.uuidString.lowercased())")
    }

    private func groupTitle(_ title: LocalizedStringKey) -> some View {
        Text(title)
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(.secondary)
            .padding(.top, ListsSpacing.s3)
            .accessibilityAddTraits(.isHeader)
    }

    private var outlineView: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 0) {
                if let parentItem, onOpenRelative != nil {
                    groupTitle("Parent")
                    relativeRow(parentItem, parent: true)
                    Divider().padding(.bottom, ListsSpacing.s2)
                }
                ForEach(DocumentOutlineRow.visible(outline, folded: folded)) { row in
                    let title = row.entry.title.isEmpty ? "Untitled Heading" : row.entry.title
                    let isTitle = row.entry.target == .title
                    let key = row.entry.navigationKey
                    let isFolded = folded.contains(key)
                    let selected = selectedHeading == key
                    HStack(spacing: 0) {
                        Button {
                            openHeading(row.entry)
                        } label: {
                            HStack(alignment: .firstTextBaseline, spacing: ListsSpacing.s3) {
                                if isTitle {
                                    Image(systemName: "doc.text")
                                        .foregroundStyle(ListsTokens.accent)
                                        .accessibilityHidden(true)
                                }
                                Text(title)
                                    .font(isTitle ? .title3.bold() : row.depth == 0 ? .headline : .body)
                                    .foregroundStyle(ListsTokens.Foreground.primary)
                                    .multilineTextAlignment(.leading)
                                    .fixedSize(horizontal: false, vertical: true)
                                Spacer(minLength: 0)
                            }
                            .padding(.vertical, ListsSpacing.s2)
                            .frame(minHeight: 44)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityAddTraits(selected ? .isSelected : [])
                        .accessibilityHint(isTitle ? "Go to the top of the page" : "Go to heading")
                        .accessibilityIdentifier("document.navigator.heading.\(row.id)")
                        .contextMenu {
                            Button(isTitle ? "Copy Link to Item" : "Copy Link to Heading", systemImage: "link") {
                                MarkdownClipboard.copyAppLink(to: currentItemId, heading: isTitle ? nil : row.entry.anchor)
                            }
                            .accessibilityIdentifier("document.navigator.copy.\(row.id)")
                        }
                        if row.hasChildren {
                            Button {
                                withAnimation(reduceMotion ? nil : .snappy) {
                                    if isFolded { folded.remove(key) } else { folded.insert(key) }
                                }
                            } label: {
                                Image(systemName: isFolded ? "chevron.forward" : "chevron.down")
                                    .font(.subheadline.weight(.semibold))
                                    .foregroundStyle(.secondary)
                                    .frame(width: 44, height: 44)
                                    .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel(isFolded ? "Expand \(title)" : "Collapse \(title)")
                            .accessibilityIdentifier("document.navigator.fold.\(row.id)")
                        }
                    }
                    .padding(.leading, CGFloat(row.depth) * (dynamicTypeSize.isAccessibilitySize ? 8 : 16))
                    .background {
                        if selected {
                            RoundedRectangle(cornerRadius: 12)
                                .fill(ListsTokens.accent.opacity(0.14))
                                .padding(.horizontal, -8)
                        }
                    }
                    if isTitle { Divider().padding(.vertical, ListsSpacing.s2) }
                }
                if !childItems.isEmpty, onOpenRelative != nil {
                    if outline.count > 1 { Divider().padding(.top, ListsSpacing.s2) }
                    groupTitle("Sub-items")
                    ForEach(childItems) { child in relativeRow(child, parent: false) }
                }
            }
            .padding(.horizontal, ListsSpacing.s5)
        }
    }

    @ViewBuilder
    private var linksView: some View {
        if connections == nil {
            ProgressView("Finding links…")
        } else if links.isEmpty, backlinks.isEmpty {
            VStack(spacing: ListsSpacing.s3) {
                Image(systemName: "link")
                    .font(.system(size: 56, weight: .light))
                    .foregroundStyle(ListsTokens.Foreground.secondary)
                Text("No Links")
                    .font(ListsTypography.title3.bold())
                    .foregroundStyle(ListsTokens.Foreground.primary)
                Text("Links to and from this document\nwill appear here.")
                    .font(ListsTypography.title3)
                    .multilineTextAlignment(.center)
                    .foregroundStyle(ListsTokens.Foreground.secondary)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .padding(.bottom, 180)
        } else {
            List {
                if links.isEmpty == false {
                    Section("From this document") {
                        ForEach(links) { link in
                            Button { onOpenLink(link) } label: { linkRow(link) }
                                .disabled(indexedRevision != revision)
                                .buttonStyle(.plain)
                                .accessibilityIdentifier("document.navigator.link.\(link.id)")
                        }
                    }
                }

                if backlinks.isEmpty == false {
                    Section("Links to this document") {
                        ForEach(backlinks) { backlink in
                            Button { onOpenBacklink(backlink) } label: {
                                Label {
                                    VStack(alignment: .leading, spacing: 3) {
                                        Text(backlink.sourceTitle)
                                            .font(ListsTypography.body.weight(.semibold))
                                            .foregroundStyle(ListsTokens.Foreground.primary)
                                            .lineLimit(1)
                                        Text(backlink.context)
                                            .font(ListsTypography.footnote)
                                            .foregroundStyle(ListsTokens.Foreground.secondary)
                                            .lineLimit(2)
                                    }
                                } icon: {
                                    Image(systemName: "arrow.turn.up.left")
                                        .foregroundStyle(ListsTokens.accent)
                                }
                            }
                            .buttonStyle(.plain)
                            .accessibilityIdentifier("document.navigator.backlink.\(backlink.id)")
                        }
                    }
                }
            }
            .listStyle(.plain)
            .scrollContentBackground(.hidden)
        }
    }

    private func linkRow(_ link: DocumentLinkEntry) -> some View {
        Label {
            VStack(alignment: .leading, spacing: 3) {
                Text(link.label)
                    .font(ListsTypography.body)
                    .foregroundStyle(ListsTokens.Foreground.primary)
                    .lineLimit(1)
                Text(link.subtitle)
                    .font(ListsTypography.footnote)
                    .foregroundStyle(ListsTokens.Foreground.secondary)
                    .lineLimit(1)
            }
        } icon: {
            Image(systemName: link.icon)
                .foregroundStyle(link.tint)
        }
    }

    private var attachmentsView: some View {
        let refs = MarkdownMediaReference.references(in: bodyText)
        return List {
            if refs.isEmpty { ContentUnavailableView("No attachments", systemImage: "paperclip") }
            ForEach(refs) { ref in
                Button {
                    onSelectFindResult(DocumentFindResult(id: "attachment-\(ref.id)", excerpt: ref.label, target: .body(ref.range)))
                } label: {
                    Label(ref.label.isEmpty ? URL(fileURLWithPath: ref.path).lastPathComponent : ref.label, systemImage: "paperclip")
                }.accessibilityIdentifier("document.navigator.attachment.\(ref.id)")
            }
        }.listStyle(.plain)
    }

    private var findView: some View {
        let request = search
        let current = searched?.source == request.source && searched?.query == request.query
        return VStack(spacing: 0) {
            HStack(spacing: ListsSpacing.s2) {
                Image(systemName: "magnifyingglass")
                    .foregroundStyle(ListsTokens.Foreground.secondary)
                TextField("Find in Document", text: $findText)
                    .accessibilityIdentifier("document.navigator.search")
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .focused($searching)
                    .submitLabel(.search)
                    .onSubmit {
                        if current {
                            if let first = found.first { onSelectFindResult(first) }
                        } else if !request.query.isEmpty {
                            submitWhenReady = request
                        }
                    }
                if !findText.isEmpty {
                    Button("Clear Search", systemImage: "xmark.circle.fill") {
                        findText = ""
                        searching = true
                    }
                    .labelStyle(.iconOnly)
                    .frame(width: 44, height: 44)
                    .foregroundStyle(.secondary)
                    .accessibilityIdentifier("document.navigator.clear")
                }
            }
            .padding(.leading, ListsSpacing.s4)
            .padding(.trailing, findText.isEmpty ? ListsSpacing.s4 : 0)
            .frame(minHeight: 44)
            .background(Color(.secondarySystemFill), in: Capsule())
            .padding(.horizontal, ListsSpacing.s5)
            .padding(.bottom, ListsSpacing.s4)

            if request.query.isEmpty {
                ContentUnavailableView("Find in document", systemImage: "magnifyingglass")
            } else if !current {
                ProgressView("Searching…")
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if found.isEmpty {
                ContentUnavailableView.search(text: findText)
            } else {
                List {
                    ForEach(found.prefix(searched?.limit ?? 0)) { result in
                        Button {
                            onSelectFindResult(result)
                        } label: {
                            excerpt(result)
                                .font(ListsTypography.body)
                                .foregroundStyle(ListsTokens.Foreground.primary)
                                .lineLimit(3)
                        }
                        .buttonStyle(.plain)
                        .accessibilityIdentifier("document.navigator.result.\(result.id)")
                        .listRowBackground(Color.clear)
                    }
                    if found.count > (searched?.limit ?? 0) {
                        Button("Show More Matches") { rowLimit += 80 }
                            .disabled(request != searched)
                            .accessibilityIdentifier("document.navigator.more")
                    }
                }
                .listStyle(.plain)
                .scrollContentBackground(.hidden)
            }
        }
        .onAppear { searching = true }
        .onChange(of: findText) { rowLimit = 80 }
        .task(id: request) {
            if submitWhenReady != request { submitWhenReady = nil }
            guard !request.query.isEmpty else { found = []; searched = nil; return }
            if request.source.body.utf8.count > 4096 {
                do { try await Task.sleep(for: .milliseconds(100)) } catch { return }
            }
            let matches = await request.matches()
            guard !Task.isCancelled else { return }
            found = matches
            searched = request
            if submitWhenReady == request {
                submitWhenReady = nil
                if let first = found.first { onSelectFindResult(first) }
            }
        }
    }
}

private enum DocumentNavigatorTab: String, CaseIterable, Identifiable {
    case outline
    case links
    case find
    case attachments

    var id: String { rawValue }

    var symbol: String {
        switch self {
        case .outline: return "list.bullet"
        case .links: return "link"
        case .find: return "magnifyingglass"
        case .attachments: return "paperclip"
        }
    }

    var accessibilityLabel: String {
        switch self {
        case .outline: return "Contents"
        case .links: return "Links"
        case .find: return "Find"
        case .attachments: return "Attachments"
        }
    }

    func count(outline: Int, links: Int) -> Int {
        switch self {
        case .outline: return outline
        case .links: return links
        case .find, .attachments: return 0
        }
    }
}

private extension DocumentLinkEntry {
    var icon: String {
        switch destination {
        case .internalItem: return "doc.text"
        case .list: return "list.bullet"
        case .external: return "safari"
        case .unresolved: return "questionmark.circle"
        }
    }

    var tint: Color {
        switch destination {
        case .internalItem, .list: return ListsTokens.accent
        case .external: return .blue
        case .unresolved: return ListsTokens.Foreground.secondary
        }
    }
}
