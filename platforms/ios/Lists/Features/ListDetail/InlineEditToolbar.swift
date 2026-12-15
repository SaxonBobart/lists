import UIKit

/// Actions raised by the inline-edit keyboard accessory bar. Implemented by
/// `InlineEditController` (the editing cell's coordinator), which holds the
/// item + store and either mutates the store directly (flag, priority, type)
/// or presents a sub-editor (date, tags) over the editing text view's window.
@MainActor
protocol InlineEditToolbarDelegate: AnyObject {
    func inlineToolbarDidTapDate()
    func inlineToolbarHasDate() -> Bool
    func inlineToolbarToggleFlag()
    func inlineToolbarIsFlagged() -> Bool
    func inlineToolbarCurrentPriority() -> Item.Priority
    func inlineToolbarSetPriority(_ priority: Item.Priority)
    func inlineToolbarDidTapTags()
    /// Quick type flip (task / note / event).
    func inlineToolbarCanChangeType() -> Bool
    func inlineToolbarCurrentType() -> Item.ItemType
    func inlineToolbarSetType(_ type: Item.ItemType)
    /// True when the item currently has a parent — move button glows blue.
    func inlineToolbarHasParent() -> Bool
    /// Start in-place move mode.
    func inlineToolbarDidTapMove()
}

/// Apple Reminders-style keyboard accessory bar shown while editing an item
/// inline: a Liquid Glass pill (geometry shared via `KeyboardGlassBar`) with a
/// spread row of SF Symbol buttons — date/time, flag, priority, tags, type,
/// and move. Buttons whose attribute is set (date, flag, priority)
/// render as a filled blue circle with a white glyph; the rest are plain
/// glyphs. Deliberately compact: every button fits, nothing scrolls.
///
/// There is no keyboard-dismiss button here — committing the edit is done by
/// the blue ✓ that pops into the navigation bar while editing.
///
/// Distinct from `MarkdownReminderToolbar`: that one performs pure text
/// transforms on the markdown editor; this one edits item metadata and can
/// open sub-editors. Lightweight pickers (priority, type) are native
/// `UIMenu`s; the heavier date and tag editors are presented by the delegate.
final class InlineEditToolbar: KeyboardGlassBar {
    private weak var delegate: InlineEditToolbarDelegate?
    private let stackView = UIStackView()
    private let dateButton = UIButton(type: .system)
    private let flagButton = UIButton(type: .system)
    private let priorityButton = UIButton(type: .system)
    private let tagButton = UIButton(type: .system)
    private let typeButton = UIButton(type: .system)
    private let moveButton = UIButton(type: .system)

    /// Six buttons share this bar, so each is a touch narrower than the shared
    /// 50pt default. The extra slack becomes wider gaps between buttons —
    /// so adjacent active (blue) fills read as distinct rather than running
    /// together — while `.equalSpacing` keeps the end buttons pinned at the 4pt
    /// concentric inset, so they still fill the pill's rounded corners exactly.
    private static let iconButtonWidth: CGFloat = ListsDensity.actionSize

    convenience init(delegate: InlineEditToolbarDelegate) {
        self.init()
        self.delegate = delegate
        setupContent()
    }

    private func setupContent() {
        stackView.axis = .horizontal
        stackView.alignment = .center
        stackView.distribution = .equalSpacing
        stackView.translatesAutoresizingMaskIntoConstraints = false
        pillContent.addSubview(stackView)

        NSLayoutConstraint.activate([
            stackView.leadingAnchor.constraint(equalTo: pillContent.leadingAnchor, constant: Self.buttonRowInset),
            stackView.trailingAnchor.constraint(equalTo: pillContent.trailingAnchor, constant: -Self.buttonRowInset),
            stackView.centerYAnchor.constraint(equalTo: pillContent.centerYAnchor)
        ])

        layoutButtons()
    }

    private func layoutButtons() {
        // Date / time / repeat / early reminder — opens a sub-editor.
        configureCircularButton(dateButton, symbol: "calendar.badge.clock", id: "inline.toolbar.date", width: Self.iconButtonWidth)
        dateButton.addAction(UIAction { [weak self] _ in
            self?.delegate?.inlineToolbarDidTapDate()
        }, for: .touchUpInside)
        stackView.addArrangedSubview(dateButton)

        // Flag — instant toggle.
        configureCircularButton(flagButton, symbol: "flag", id: "inline.toolbar.flag", width: Self.iconButtonWidth)
        flagButton.addAction(UIAction { [weak self] _ in
            self?.delegate?.inlineToolbarToggleFlag()
            self?.refresh()
        }, for: .touchUpInside)
        stackView.addArrangedSubview(flagButton)

        // Priority — native menu.
        configureCircularButton(priorityButton, symbol: "exclamationmark.circle", id: "inline.toolbar.priority", width: Self.iconButtonWidth)
        priorityButton.showsMenuAsPrimaryAction = true
        priorityButton.menu = makePriorityMenu()
        stackView.addArrangedSubview(priorityButton)

        // Tags — opens the inline tag editor.
        configureCircularButton(tagButton, symbol: "number", id: "inline.toolbar.tags", width: Self.iconButtonWidth)
        tagButton.addAction(UIAction { [weak self] _ in
            self?.delegate?.inlineToolbarDidTapTags()
        }, for: .touchUpInside)
        stackView.addArrangedSubview(tagButton)

        // Type — quick task / note / event flip. The glyph mirrors the row's
        // current leading-control grammar, so it reads as "what this is".
        configureCircularButton(typeButton, symbol: "circle", id: "inline.toolbar.type", width: Self.iconButtonWidth)
        typeButton.showsMenuAsPrimaryAction = true
        typeButton.menu = makeTypeMenu()
        stackView.addArrangedSubview(typeButton)

        // Move control — starts move mode to choose/change list or parent.
        configureCircularButton(moveButton, symbol: "arrow.up.and.down.and.arrow.left.and.right", id: "inline.toolbar.move", width: Self.iconButtonWidth)
        moveButton.accessibilityLabel = "Move"
        moveButton.addAction(UIAction { [weak self] _ in
            self?.delegate?.inlineToolbarDidTapMove()
        }, for: .touchUpInside)
        stackView.addArrangedSubview(moveButton)

        refresh()
    }

    /// Re-derive each button's appearance from the live item state. A button
    /// whose attribute is set fills with a blue circle + white glyph (date /
    /// flag / priority); the others stay plain. Called after a toggle and
    /// whenever the bar reappears.
    func refresh() {
        dateButton.accessibilityLabel = String(localized: "Date and time")
        flagButton.accessibilityLabel = String(localized: "Flag")
        priorityButton.accessibilityLabel = String(localized: "Priority")
        tagButton.accessibilityLabel = String(localized: "Tags")
        typeButton.accessibilityLabel = String(localized: "Change type")
        let hasDate = delegate?.inlineToolbarHasDate() ?? false
        dateButton.accessibilityValue = hasDate ? String(localized: "Set") : String(localized: "Not set")
        setActive(dateButton, hasDate)

        let flagged = delegate?.inlineToolbarIsFlagged() ?? false
        setButtonSymbol(flagButton, flagged ? "flag.fill" : "flag")
        setActive(flagButton, flagged)
        flagButton.accessibilityValue = flagged ? String(localized: "On") : String(localized: "Off")

        priorityButton.menu = makePriorityMenu()
        let priority = delegate?.inlineToolbarCurrentPriority() ?? .none
        setActive(priorityButton, priority != .none)
        priorityButton.accessibilityValue = priority.displayName

        typeButton.isHidden = !(delegate?.inlineToolbarCanChangeType() ?? false)
        typeButton.menu = makeTypeMenu()
        let type = delegate?.inlineToolbarCurrentType() ?? .task
        setButtonSymbol(typeButton, Self.typeSymbol(type))
        typeButton.accessibilityValue = type.documentDisplayName
        setActive(typeButton, false)

        // The date/time button always uses the calendar+clock glyph — for every
        // type. (It used to swap to a plain `calendar` for events, but that
        // duplicated the event type icon sitting two buttons over.)

        setActive(tagButton, false)

        let hasParent = delegate?.inlineToolbarHasParent() ?? false
        setActive(moveButton, hasParent)
        moveButton.accessibilityValue = hasParent ? String(localized: "Nested") : String(localized: "Top level")
    }

    private func makePriorityMenu() -> UIMenu {
        let current = delegate?.inlineToolbarCurrentPriority() ?? .none
        let options: [(String, Item.Priority)] = [
            ("None", .none), ("Low", .low), ("Medium", .medium), ("High", .high)
        ]
        let actions = options.map { (title, priority) in
            UIAction(
                title: title,
                state: priority == current ? .on : .off
            ) { [weak self] _ in
                self?.delegate?.inlineToolbarSetPriority(priority)
                self?.refresh()
            }
        }
        return UIMenu(title: "Priority", children: actions)
    }

    private func makeTypeMenu() -> UIMenu {
        let current = delegate?.inlineToolbarCurrentType() ?? .task
        let makeAction = { [weak self] (type: Item.ItemType) in
            UIAction(
                title: type.documentDisplayName,
                image: UIImage(systemName: type.documentGlyph),
                state: type == current ? .on : .off
            ) { _ in
                self?.delegate?.inlineToolbarSetType(type)
                self?.refresh()
            }
        }
        let systemItems = UIMenu(
            options: .displayInline,
            children: Item.ItemType.compactMenuOrder.map(makeAction)
        )
        return UIMenu(children: [systemItems])
    }

    private static func typeSymbol(_ type: Item.ItemType) -> String {
        type.documentGlyph
    }

}
