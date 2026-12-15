import SwiftUI

/// All existing items use the same schedule fields as Quick Capture. Cancel
/// leaves the store alone, and confirming patches only the fields that changed.
struct InlineDateTimePopover: View {
    let itemId: UUID
    let store: ItemStore
    @Environment(\.dismiss) private var dismiss
    @State private var initial: QuickCaptureDraft
    @State private var draft: QuickCaptureDraft
    @State private var picker: SchedulePicker = .none
    @State private var rejected = false

    init(item: Item, store: ItemStore) {
        self.itemId = item.id
        self.store = store
        let initial = QuickCaptureDraft.editingSchedule(of: item)
        _initial = State(initialValue: initial)
        _draft = State(initialValue: initial)
    }

    var body: some View {
        NavigationStack {
            Form {
                ItemScheduleFields(store: store, draft: $draft, expandedPicker: $picker,
                                   showsDetails: true, idPrefix: "inline.datetime")
                if draft.selectedType == .event {
                    Section {
                        Toggle(isOn: $draft.completable) {
                            DetailFormRowLabel(title: "Completable", systemImage: "checkmark.circle")
                        }
                        .tint(.green)
                        .accessibilityIdentifier("inline.datetime.completable")
                    }
                }
            }
            .listSectionSpacing(.compact)
            .scrollContentBackground(.hidden)
            .background(Color(.systemGroupedBackground))
            .scrollEdgeEffectStyle(.soft, for: .top)
            .navigationTitle("Date & Time")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("Cancel", systemImage: "xmark") { dismiss() }
                        .tint(.primary)
                        .accessibilityIdentifier("inline.datetime.cancel")
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button(action: apply) {
                        Image(systemName: "checkmark")
                            .fontWeight(.semibold)
                            .foregroundStyle(.white)
                            .accessibilityLabel("Done")
                    }
                    .buttonStyle(.borderedProminent)
                    .buttonBorderShape(.circle)
                    .tint(ListsTokens.accent)
                    .accessibilityIdentifier("inline.datetime.done")
                }
            }
            .alert("Couldn’t Update Date & Time", isPresented: $rejected) {
                Button("OK", role: .cancel) {}.accessibilityIdentifier("inline.datetime.error.dismiss")
            } message: {
                Text("The item may have changed. Close the editor and check the item before trying again.")
            }
        }
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
    }

    private func apply() {
        guard let live = store.item(itemId),
              let item = draft.applyingSchedule(to: live, from: initial),
              item == live || store.applyUpdateSync(item) else {
            rejected = true
            return
        }
        dismiss()
    }
}
