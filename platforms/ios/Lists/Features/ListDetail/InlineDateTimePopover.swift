import SwiftUI

/// All existing items use the same schedule fields as Quick Capture. Cancel
/// leaves the store alone, and confirming patches only the fields that changed.
struct InlineDateTimePopover: View {
    enum Start: String, Identifiable {
        case edit, reminder, dueOnly
        var id: String { rawValue }
    }

    let itemId: UUID
    let store: ItemStore
    @Environment(\.dismiss) private var dismiss
    @State private var initial: QuickCaptureDraft
    @State private var draft: QuickCaptureDraft
    @State private var picker: SchedulePicker = .none
    @State private var rejected = false

    @State private var detent: PresentationDetent
    @State private var creatingFirstSchedule: Bool

    init(item: Item, store: ItemStore, start: Start = .edit) {
        self.itemId = item.id
        self.store = store
        let initial = QuickCaptureDraft.editingSchedule(of: item)
        _initial = State(initialValue: initial)
        var proposal = initial
        let choosing = start != .edit && QuickCaptureDraft.offersFirstReminder(for: item)
        if choosing { proposal.prepareDatePicker(withReminder: start == .reminder) }
        _creatingFirstSchedule = State(initialValue: choosing)
        _draft = State(initialValue: proposal)
        _picker = State(initialValue: choosing ? .date : .none)
        _detent = State(initialValue: choosing ? .large : .medium)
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
            #if !os(visionOS)
            .scrollEdgeEffectStyle(.soft, for: .top)
            #endif
            .navigationTitle("Date & Time")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("Cancel", systemImage: "xmark") { dismiss() }
                        .tint(ListsTokens.neutralControlTint)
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
        .presentationDetents([.medium, .large], selection: $detent)
        .presentationDragIndicator(.visible)
    }

    private func apply() {
        let proposal = draft, original = initial, requiresEmpty = creatingFirstSchedule
        guard store.applyEditorChangeSync(itemId, change: { live in
            guard !requiresEmpty || QuickCaptureDraft.offersFirstReminder(for: live) else { return nil }
            return proposal.applyingSchedule(to: live, from: original)
        }) != nil else {
            rejected = true
            return
        }
        dismiss()
    }
}
