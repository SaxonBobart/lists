import SwiftUI

struct QuickCaptureDetailsSection: View {
    let showsCompletable: Bool
    @Binding var completable: Bool
    @Binding var flagged: Bool
    @Binding var priority: Item.Priority
    @Binding var tags: [String]
    @Binding var section: String?
    let sectionDisplayName: (String) -> String?
    let onShowSectionPicker: () -> Void

    var body: some View {
        Section("Organization") {
            if showsCompletable {
                CaptureCompletableToggle(completable: $completable)
            }

            Toggle(isOn: $flagged) {
                DetailFormRowLabel(
                    title: "Flag",
                    subtitle: nil,
                    systemImage: flagged ? "flag.fill" : "flag",
                    iconColor: flagged ? ListsTokens.Semantic.warning : nil
                )
            }
            .tint(.green)
            .accessibilityIdentifier("quickcapture.flag")

            ItemPriorityPickerRow(priority: $priority)
                .accessibilityIdentifier("quickcapture.priority")

            HStack(alignment: .top, spacing: 12) {
                Image(systemName: "number")
                    .font(.body)
                    .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
                    .foregroundStyle(.secondary)
                    .frame(width: 24, alignment: .center)
                    .padding(.top, 1)

                TagInputView(tags: $tags)
                    .accessibilityIdentifier("quickcapture.tags")
            }
            .padding(.vertical, 2)

            CaptureSectionButton(name: section.flatMap(sectionDisplayName), onShowSectionPicker: onShowSectionPicker)
        }
    }
}

struct CaptureSectionButton: View {
    let name: String?
    let onShowSectionPicker: () -> Void

    var body: some View {
        Button(action: onShowSectionPicker) {
            DetailFormDisclosureRowLabel(
                title: "Section",
                value: name ?? "None",
                systemImage: "square.dashed"
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("quickcapture.section")
    }
}

struct CaptureCompletableToggle: View {
    @Binding var completable: Bool

    var body: some View {
        Toggle(isOn: $completable) {
            DetailFormRowLabel(title: "Completable", systemImage: "checkmark.circle")
        }
        .tint(.green)
        .accessibilityIdentifier("quickcapture.completable")
    }
}
