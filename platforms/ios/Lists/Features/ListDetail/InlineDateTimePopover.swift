import SwiftUI

/// All existing items use the same schedule fields as Quick Capture. Cancel
/// leaves the store alone, and confirming patches only the fields that changed.
struct InlineDateTimePopover: View {
    enum Start: String, Identifiable {
        case edit, reminder, dueOnly
        var id: String { rawValue }
    }

    // Keep the opening revision and the staged fields together when SwiftUI
    // recreates the sheet after another surface edits the same item.
    private enum Destination {
        case item(UUID, initial: QuickCaptureDraft, requiresEmpty: Bool)
        case capture(Binding<QuickCaptureDraft>)
    }

    @State private var destination: Destination
    let store: ItemStore
    @Environment(\.dismiss) private var dismiss
    @State private var draft: QuickCaptureDraft
    @State private var picker: SchedulePicker = .none
    @State private var rejected = false

    @State private var detent: PresentationDetent

    init(item: Item, store: ItemStore, start: Start = .edit) {
        self.store = store
        let initial = QuickCaptureDraft.editingSchedule(of: item)
        var proposal = initial
        let choosing = start != .edit && QuickCaptureDraft.offersFirstReminder(for: item)
        if choosing { proposal.prepareDatePicker(withReminder: start == .reminder) }
        _destination = State(initialValue: .item(item.id, initial: initial, requiresEmpty: choosing))
        _draft = State(initialValue: proposal)
        _picker = State(initialValue: choosing ? .date : .none)
        _detent = State(initialValue: choosing ? .large : .medium)
    }

    init(capture: Binding<QuickCaptureDraft>, store: ItemStore) {
        self.store = store
        let proposal = capture.wrappedValue.quickScheduleProposal()
        let time = proposal.selectedType != .event && proposal.hasTime
        _draft = State(initialValue: proposal)
        _picker = State(initialValue: time ? .time : .none)
        _detent = State(initialValue: time ? .large : .medium)
        _destination = State(initialValue: .capture(capture))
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
        switch destination {
        case .capture(let capture):
            capture.wrappedValue = draft
        case let .item(id, initial, requiresEmpty):
            let proposal = draft
            guard store.applyEditorChangeSync(id, change: { live in
                guard !requiresEmpty || QuickCaptureDraft.offersFirstReminder(for: live) else { return nil }
                return proposal.applyingSchedule(to: live, from: initial)
            }) != nil else {
                rejected = true
                return
            }
        }
        dismiss()
    }
}
