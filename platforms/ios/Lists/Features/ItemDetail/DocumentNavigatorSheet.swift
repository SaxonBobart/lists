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

    @State private var selectedTab: DocumentNavigatorTab = .outline
    @State private var findText = ""

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @State private var folded: Set<String> = []
    @State private var connections: DocumentConnections?
    @State private var outline: [DocumentOutlineEntry] = []

    private var links: [DocumentLinkEntry] { connections?.links ?? [] }
    private var backlinks: [DocumentBacklinkEntry] { connections?.backlinks ?? [] }

    private var findResults: [DocumentFindResult] {
        DocumentMarkdownIndex.find(findText, title: title, body: bodyText)
    }

    var body: some View {
        NavigationStack {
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
        .onAppear {
            outline = DocumentMarkdownIndex.outline(title: title, body: bodyText)
        }
        .task {
            let result = await DocumentConnections.load(itemID: currentItemId, title: title, body: bodyText,
                                                        items: items, lists: lists, fileNames: documentFileNames)
            if !Task.isCancelled { connections = result }
        }
        .presentationDetents([.large])
        .presentationDragIndicator(.hidden)
    }

    private var tabBar: some View {
        HStack(spacing: 0) {
            ForEach(DocumentNavigatorTab.allCases) { tab in
                let count = tab.count(outline: outline.count, links: links.count + backlinks.count)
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

    private var outlineView: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 0) {
                ForEach(DocumentOutlineRow.visible(outline, folded: folded)) { row in
                    let title = row.entry.title.isEmpty ? "Untitled Heading" : row.entry.title
                    let isTitle = row.entry.target == .title
                    let isFolded = folded.contains(row.id)
                    HStack(spacing: 0) {
                        Button {
                            onSelectOutline(row.entry)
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
                        .accessibilityHint(isTitle ? "Go to the top of the page" : "Go to heading")
                        .accessibilityIdentifier("document.navigator.heading.\(row.id)")
                        if row.hasChildren {
                            Button {
                                withAnimation(reduceMotion ? nil : .snappy) {
                                    if isFolded { folded.remove(row.id) } else { folded.insert(row.id) }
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
                    if isTitle { Divider().padding(.vertical, ListsSpacing.s2) }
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
        VStack(spacing: 0) {
            HStack(spacing: ListsSpacing.s2) {
                Image(systemName: "magnifyingglass")
                    .foregroundStyle(ListsTokens.Foreground.secondary)
                TextField("Find in Document", text: $findText)
                    .accessibilityIdentifier("document.navigator.search")
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
            }
            .padding(.horizontal, ListsSpacing.s4)
            .frame(height: 44)
            .background(Color(.secondarySystemFill), in: Capsule())
            .padding(.horizontal, ListsSpacing.s5)
            .padding(.bottom, ListsSpacing.s4)

            if findText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                ContentUnavailableView("Find in document", systemImage: "magnifyingglass")
            } else if findResults.isEmpty {
                ContentUnavailableView.search(text: findText)
            } else {
                List(findResults) { result in
                    Button {
                        onSelectFindResult(result)
                    } label: {
                        Text(result.excerpt)
                            .font(ListsTypography.body)
                            .foregroundStyle(ListsTokens.Foreground.primary)
                            .lineLimit(2)
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("document.navigator.result.\(result.id)")
                    .listRowBackground(Color.clear)
                }
                .listStyle(.plain)
                .scrollContentBackground(.hidden)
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
