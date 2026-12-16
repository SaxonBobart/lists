import SwiftUI

/// Picks what a single tap on a list's "+" creates inline. Long-press on
/// the "+" still opens the full capture sheet regardless of this choice.
struct DefaultNewItemTypeRow: View {
    @Binding var selection: Item.ItemType

    var body: some View {
        Picker(selection: $selection) {
            ForEach(Item.ItemType.allCases, id: \.self) { type in
                Text(Self.label(type)).tag(type)
            }
        } label: {
            SettingsRowLabel(title: "Default Item Type", icon: "plus")
        }
        .pickerStyle(.menu)
        .tint(ListsTokens.Foreground.secondary)
        .accessibilityIdentifier("settings.defaultNewItemType.menu")
    }

    private static func label(_ type: Item.ItemType) -> String {
        switch type {
        case .task: "Task"
        case .note: "Note"
        case .event: "Event"
        }
    }

}

enum TitleTapBehavior: String {
    case inline, open, custom
    static let key = "lists.titleTap"

    var label: LocalizedStringKey {
        switch self {
        case .inline: "Edit Inline"
        case .open: "Open Item"
        case .custom: "By Item Type"
        }
    }

    static func edits(_ type: Item.ItemType, defaults: UserDefaults = .standard) -> Bool {
        let mode = defaults.string(forKey: key)
        if mode == custom.rawValue {
            return defaults.string(forKey: key + "." + type.rawValue) != open.rawValue
        }
        return mode != open.rawValue
    }
}

struct TitleTapSettings: View {
    @AppStorage(TitleTapBehavior.key) private var mode = TitleTapBehavior.inline

    var body: some View {
        ChoiceMenu(selection: $mode, identifier: "settings.title.tap", allowsCustom: true) {
            SettingsRowLabel(title: "Title Tap", icon: "hand.tap")
        }
        if mode == .custom {
            ForEach(Item.ItemType.allCases, id: \.self) { type in
                TypeChoice(type: type)
            }
        }
    }

    private struct TypeChoice: View {
        let type: Item.ItemType
        @AppStorage private var choice: TitleTapBehavior

        init(type: Item.ItemType) {
            self.type = type
            _choice = AppStorage(wrappedValue: .inline, TitleTapBehavior.key + "." + type.rawValue)
        }

        var body: some View {
            ChoiceMenu(selection: $choice, identifier: "settings.title.tap." + type.rawValue) {
                Text(type.rawValue.capitalized)
            }
        }
    }

    private struct ChoiceMenu<Content: View>: View {
        @Binding var selection: TitleTapBehavior
        let identifier: String
        var allowsCustom = false
        @ViewBuilder var content: () -> Content

        var body: some View {
            Menu {
                Picker("Title Tap", selection: $selection) {
                    ForEach(choices, id: \.self) { choice in
                        Text(choice.label).tag(choice)
                            .accessibilityIdentifier(identifier + "." + choice.rawValue)
                    }
                }.pickerStyle(.inline)
            } label: {
                HStack {
                    content()
                    Spacer()
                    Text(selection.label).foregroundStyle(.secondary)
                    Image(systemName: "chevron.up.chevron.down")
                        .font(.caption.weight(.medium)).foregroundStyle(.secondary)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier(identifier)
        }

        private var choices: [TitleTapBehavior] {
            allowsCustom ? [.inline, .open, .custom] : [.inline, .open]
        }
    }
}
