import SwiftUI
import UIKit

struct DatabaseTableLine: Identifiable, Equatable {
    let id: String
    let title: String?
    let row: DatabaseQuery.Row?
    var minimumHeight: CGFloat? = nil
    /// Set on the inline "New Item" line closing each group: the group id
    /// a typed item joins ("" when the view is ungrouped).
    var addGroup: String? = nil
    var childrenExpanded: Bool? = nil
    var entryContext: DatabaseInlineEntry.Context? = nil
    static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.id == rhs.id && lhs.title == rhs.title && lhs.minimumHeight == rhs.minimumHeight && lhs.addGroup == rhs.addGroup
            && lhs.childrenExpanded == rhs.childrenExpanded && lhs.entryContext == rhs.entryContext && lhs.row?.item == rhs.row?.item
            && lhs.row?.depth == rhs.row?.depth && lhs.row?.isContext == rhs.row?.isContext
    }
}

/// A single native collection scrolls on both axes. A row has one title
/// cell and one property strip. Real title cells stay at the leading edge
/// while the user pans, so the same title stays tappable and accessible.
enum DatabaseTablePart: Hashable {
    case title, values, full
}

struct DatabaseTableMetrics: Equatable {
    let titleWidth: CGFloat
    let valueWidths: [CGFloat]
    let pinsTitle: Bool

    var contentWidth: CGFloat { titleWidth + valueWidths.reduce(0, +) }

    /// Pan only enough to uncover the focused control. The title counts as
    /// occupied space, including when iOS has already scrolled for a keyboard.
    func offset(revealingValue index: Int, viewport: CGFloat, current: CGFloat) -> CGFloat {
        guard valueWidths.indices.contains(index), viewport > 0 else { return current }
        let start = titleWidth + valueWidths.prefix(index).reduce(0, +)
        let end = start + valueWidths[index]
        let latest = start - (pinsTitle ? titleWidth : 0)
        return max(0, min(contentWidth - viewport, latest, max(current, end - viewport)))
    }

    init(viewport: CGFloat, preferredTitle: CGFloat,
         preferredValues: [CGFloat], accessibility: Bool, hierarchical: Bool = false) {
        let available = max(1, viewport)
        guard !preferredValues.isEmpty else {
            titleWidth = available
            valueWidths = []
            pinsTitle = false
            return
        }
        let pinned = !accessibility && available >= 300
        pinsTitle = pinned
        // Keep at least one property readable on a phone. At accessibility
        // sizes the title can pan away to allow full-width value editors.
        let proposed = pinned ? min(preferredTitle, max(144, floor(available * 0.46))) : min(available, preferredTitle)
        let compactTitle = min(proposed, max(150, floor(available * 0.4)))
        let pairWidth = preferredValues.prefix(2).reduce(0, +)
        // Let two short leading properties fit together on a phone. A small
        // reduction can move a unit onto the second header line, but should
        // never shrink a full-width date or text editor into a sliver.
        if pinned, !hierarchical, preferredValues.count >= 2, pairWidth > 0,
           pairWidth > available - proposed, pairWidth * 0.88 <= available - compactTitle {
            let title = max(compactTitle, floor(available - pairWidth))
            let space = available - title
            let first = round(space * preferredValues[0] / pairWidth)
            titleWidth = title
            valueWidths = [first, space - first] + preferredValues.dropFirst(2).map { min($0, space) }
        } else {
            let minimumValue = max(1, available - proposed) / CGFloat(preferredValues.count)
            titleWidth = proposed
            valueWidths = preferredValues.map { min(max($0, minimumValue), pinned ? available - proposed : available) }
        }
    }
}

struct DatabaseColumnFocus: Equatable {
    let id = UUID()
    let key: String
}

/// Limit dismissal to the table being left. Presenting a document while
/// the field is first responder can otherwise restore its keyboard on Back.
@MainActor final class DatabaseTableFocus {
    weak var collection: UICollectionView?
    func finish() { collection?.endEditing(true) }
}

struct BoundedDatabaseTable<Header: View, RowContent: View>: UIViewControllerRepresentable {
    let lines: [DatabaseTableLine]
    let keys: [String]
    let fields: [DatabaseField]
    let metrics: DatabaseTableMetrics
    let reveal: DatabaseColumnFocus?
    let focus: DatabaseTableFocus
    let rowHeight: CGFloat
    let headerHeight: CGFloat
    let dynamicTypeSize: DynamicTypeSize
    let colorScheme: ColorScheme
    @ViewBuilder let header: (DatabaseTablePart) -> Header
    @ViewBuilder let rowContent: (DatabaseTableLine, DatabaseTablePart) -> RowContent

    func makeCoordinator() -> Coordinator { Coordinator(parent: self) }
    func makeUIViewController(context: Context) -> UICollectionViewController {
        let controller = UICollectionViewController(collectionViewLayout: DatabaseTableLayout())
        let collection = controller.collectionView!
        collection.backgroundColor = .clear
        collection.bounces = false
        collection.alwaysBounceHorizontal = false
        collection.alwaysBounceVertical = false
        #if !os(visionOS)
        collection.keyboardDismissMode = .interactive
        #endif
        collection.contentInsetAdjustmentBehavior = .never
        collection.accessibilityIdentifier = "database.table.scroll"
        focus.collection = collection
        context.coordinator.attach(collection)
        return controller
    }

    func updateUIViewController(_ controller: UICollectionViewController, context: Context) {
        context.coordinator.update(self, collection: controller.collectionView)
    }

    struct Cell: Hashable {
        let line: String
        let part: DatabaseTablePart
    }

    @MainActor final class Coordinator {
        var parent: BoundedDatabaseTable
        var previous: [String: DatabaseTableLine] = [:]
        var source: UICollectionViewDiffableDataSource<Int, Cell>?

        init(parent: BoundedDatabaseTable) { self.parent = parent }

        lazy var registration = UICollectionView.CellRegistration<UICollectionViewCell, Cell> { [weak self] cell, _, key in
            guard let self, let line = previous[key.line] else { return }
            cell.backgroundConfiguration = .clear()
            cell.contentConfiguration = UIHostingConfiguration {
                parent.rowContent(line, key.part)
                    .environment(\.dynamicTypeSize, parent.dynamicTypeSize)
                    .environment(\.colorScheme, parent.colorScheme)
                    .id(key)
            }.margins(.all, 0)
        }

        func attach(_ collection: UICollectionView) {
            for kind in DatabaseTableLayout.headers {
                collection.register(UICollectionViewCell.self, forSupplementaryViewOfKind: kind, withReuseIdentifier: kind)
            }
            let cellRegistration = registration
            source = UICollectionViewDiffableDataSource<Int, Cell>(collectionView: collection) { collection, index, key in
                collection.dequeueConfiguredReusableCell(using: cellRegistration, for: index, item: key)
            }
            source?.supplementaryViewProvider = { [weak self] collection, kind, index in
                let cell = collection.dequeueReusableSupplementaryView(ofKind: kind, withReuseIdentifier: kind, for: index) as! UICollectionViewCell
                self?.configureHeader(cell, kind: kind)
                return cell
            }
        }

        private func configureHeader(_ cell: UICollectionViewCell, kind: String) {
            let part: DatabaseTablePart = kind == DatabaseTableLayout.titleHeader ? .title : .values
            cell.contentConfiguration = UIHostingConfiguration {
                parent.header(part)
                    .environment(\.dynamicTypeSize, parent.dynamicTypeSize)
                    .environment(\.colorScheme, parent.colorScheme)
            }.margins(.all, 0)
        }

        func update(_ next: BoundedDatabaseTable, collection: UICollectionView) {
            let changedColumns = parent.keys != next.keys || parent.fields != next.fields || parent.metrics != next.metrics
                || parent.dynamicTypeSize != next.dynamicTypeSize || parent.colorScheme != next.colorScheme
            var identifiers: [Cell] = []
            var geometry: [DatabaseTableLayout.Geometry] = []
            var changed: [Cell] = []
            let lastSnapshot = source?.snapshot()
            let previousIDs = lastSnapshot?.itemIdentifiers ?? []
            let known = Set(previousIDs)
            for line in next.lines {
                let height = line.title != nil ? next.headerHeight : line.minimumHeight ?? next.rowHeight
                let parts: [DatabaseTablePart] = line.row == nil ? [.full] : next.metrics.valueWidths.isEmpty ? [.title] : [.title, .values]
                for part in parts {
                    let key = Cell(line: line.id, part: part)
                    identifiers.append(key)
                    geometry.append(.init(part: part, height: height))
                    if known.contains(key), changedColumns || previous[line.id] != line { changed.append(key) }
                }
            }
            let reveal = next.reveal != parent.reveal ? next.reveal : nil
            parent = next
            previous = Dictionary(uniqueKeysWithValues: next.lines.map { ($0.id, $0) })
            if let layout = collection.collectionViewLayout as? DatabaseTableLayout {
                layout.setMetrics(metrics: next.metrics, headerHeight: next.headerHeight, geometry: geometry)
            }
            if !changed.isEmpty || previousIDs != identifiers || lastSnapshot?.numberOfSections != 1 {
                var snapshot = NSDiffableDataSourceSnapshot<Int, Cell>()
                snapshot.appendSections([0])
                snapshot.appendItems(identifiers)
                snapshot.reconfigureItems(changed)
                source?.apply(snapshot, animatingDifferences: false)
            }
            if let reveal, let column = next.keys.firstIndex(of: reveal.key), column > 0 {
                let x = next.metrics.offset(revealingValue: column - 1, viewport: collection.bounds.width,
                                            current: collection.contentOffset.x)
                if abs(x - collection.contentOffset.x) > 0.5 {
                    collection.setContentOffset(CGPoint(x: x, y: collection.contentOffset.y), animated: !UIAccessibility.isReduceMotionEnabled)
                }
            }
            guard changedColumns else { return }
            for kind in DatabaseTableLayout.headers {
                for case let cell as UICollectionViewCell in collection.visibleSupplementaryViews(ofKind: kind) {
                    configureHeader(cell, kind: kind)
                }
            }
        }
    }
}

/// Horizontal and vertical panning only change the visible attributes. The
/// geometry of thousands of off-screen rows is independent of scroll offset.
@MainActor final class DatabaseTableLayout: UICollectionViewLayout {
    static let titleHeader = "database.table.titleheader"
    static let headers = [UICollectionView.elementKindSectionHeader, titleHeader]
    struct Geometry: Equatable {
        let part: DatabaseTablePart
        let height: CGFloat
    }
    private var metrics = DatabaseTableMetrics(viewport: 1, preferredTitle: 1, preferredValues: [], accessibility: false)
    private var headerHeight: CGFloat = 44
    private var geometry: [Geometry] = []
    private var frames: [CGRect] = []
    private var size = CGSize.zero
    private var preparedWidth: CGFloat = -1
    private var metricsChanged = true

    func setMetrics(metrics: DatabaseTableMetrics, headerHeight: CGFloat, geometry: [Geometry]) {
        guard self.metrics != metrics || self.headerHeight != headerHeight || self.geometry != geometry else { return }
        self.metrics = metrics
        self.headerHeight = headerHeight
        self.geometry = geometry
        metricsChanged = true
        invalidateLayout()
    }

    override func prepare() {
        guard let collectionView, metricsChanged || preparedWidth != collectionView.bounds.width else { return }
        metricsChanged = false
        preparedWidth = collectionView.bounds.width
        let width = max(metrics.contentWidth, preparedWidth)
        var y = headerHeight
        frames = geometry.map { cell in
            switch cell.part {
            case .values:
                return CGRect(x: metrics.titleWidth, y: y - cell.height,
                              width: width - metrics.titleWidth, height: cell.height)
            case .full, .title:
                defer { y += cell.height }
                return CGRect(x: 0, y: y, width: cell.part == .full ? preparedWidth : metrics.titleWidth, height: cell.height)
            }
        }
        size = CGSize(width: width, height: y)
    }

    override var collectionViewContentSize: CGSize { size }
    override func shouldInvalidateLayout(forBoundsChange newBounds: CGRect) -> Bool { true }
    private var leading: CGFloat { max(0, collectionView?.contentOffset.x ?? 0) }

    override func layoutAttributesForItem(at indexPath: IndexPath) -> UICollectionViewLayoutAttributes? {
        guard frames.indices.contains(indexPath.item), geometry.indices.contains(indexPath.item) else { return nil }
        let attributes = UICollectionViewLayoutAttributes(forCellWith: indexPath)
        var frame = frames[indexPath.item]
        let part = geometry[indexPath.item].part
        if part == .full || (part == .title && metrics.pinsTitle) {
            frame.origin.x = leading
            attributes.zIndex = 1
        }
        attributes.frame = frame
        return attributes
    }

    override func layoutAttributesForSupplementaryView(ofKind kind: String, at indexPath: IndexPath) -> UICollectionViewLayoutAttributes? {
        guard Self.headers.contains(kind) else { return nil }
        let title = kind == Self.titleHeader
        if !title && metrics.valueWidths.isEmpty { return nil }
        let attributes = UICollectionViewLayoutAttributes(forSupplementaryViewOfKind: kind, with: indexPath)
        let x = title ? (metrics.pinsTitle ? leading : 0) : metrics.titleWidth
        let width = title ? metrics.titleWidth : size.width - metrics.titleWidth
        attributes.frame = CGRect(x: x, y: max(0, collectionView?.contentOffset.y ?? 0),
                                  width: max(0, width), height: headerHeight)
        attributes.zIndex = title ? 1001 : 1000
        return attributes
    }

    override func layoutAttributesForElements(in rect: CGRect) -> [UICollectionViewLayoutAttributes]? {
        var low = 0, high = frames.count
        while low < high {
            let middle = (low + high) / 2
            if frames[middle].maxY < rect.minY { low = middle + 1 } else { high = middle }
        }
        var result: [UICollectionViewLayoutAttributes] = []
        var index = low
        while index < frames.count && frames[index].minY <= rect.maxY {
            if let attributes = layoutAttributesForItem(at: IndexPath(item: index, section: 0)) { result.append(attributes) }
            index += 1
        }
        for kind in Self.headers {
            if let header = layoutAttributesForSupplementaryView(ofKind: kind, at: IndexPath(item: 0, section: 0)) {
                result.append(header)
            }
        }
        return result
    }
}
