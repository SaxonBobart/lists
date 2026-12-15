import SwiftUI

/// One draft survives type changes. The common actions for each type are
/// visible immediately, with the rest of the form behind Details.
struct QuickCaptureSheet: View {
    let store: ItemStore
    let initialSchedule: CalendarCaptureSchedule?
    let onOpenCreatedItem: (Item) -> Void

    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var bridge = DocumentFocusBridge()
    @State private var formatSession: MarkdownFormatPanelSession?

    private let pasteOnOpen: Bool
    @State private var didPasteOnOpen = false
    @State private var confirmReplacement = false
    @State private var clipboardPayload: ItemClipboardPayload?
    @State private var draft: QuickCaptureDraft
    @State private var initialDraft: QuickCaptureDraft
    @State private var showsDetails = false

    private enum ExpandedPicker { case none, date, time }
    @State private var expandedPicker: ExpandedPicker = .none
    @State private var showRepeatCustom = false
    @State private var showEarlyCustom = false
    @State private var showTimeZonePicker = false
    @State private var showSectionPicker = false
    @State private var showDiscardConfirm = false
    @State private var isSaving = false
    @State private var showSaveError = false
    @State private var saveErrorMessage = ""
    @State private var pendingDismiss = false
    @State private var itemToOpenAfterDismiss: Item?

    init(
        store: ItemStore,
        defaultListId: String = ItemList.inboxId,
        defaultSection: String? = nil,
        defaultNewItemType: Item.ItemType = .task,
        initialSchedule: CalendarCaptureSchedule? = nil,
        pasteOnOpen: Bool = false,
        onOpenCreatedItem: @escaping (Item) -> Void = { _ in }
    ) {
        self.store = store
        self.initialSchedule = initialSchedule
        self.pasteOnOpen = pasteOnOpen
        self.onOpenCreatedItem = onOpenCreatedItem
        let initial = QuickCaptureDraft.newItem(
            type: defaultNewItemType, listID: defaultListId,
            section: defaultSection, schedule: initialSchedule
        )
        _draft = State(initialValue: initial)
        _initialDraft = State(initialValue: initial)
    }

    private var isDirty: Bool { draft.hasChanges(from: initialDraft) }

    var body: some View {
        NavigationStack {
            form
                .onDisappear {
                    guard let item = itemToOpenAfterDismiss else { return }
                    itemToOpenAfterDismiss = nil
                    onOpenCreatedItem(item)
                }
                .disabled(isSaving)
                .safeAreaInset(edge: .top, spacing: 0) {
                    QuickCaptureTypePicker(selection: Binding(
                        get: { draft.selectedType },
                        set: { type in
                            expandedPicker = .none
                            draft.selectType(type)
                        }
                    ))
                    .glassEffect()
                    .padding(.horizontal, 16)
                    .padding(.vertical, 8)
                    .disabled(isSaving)
                }
                .background {
                    SheetDismissInterceptor(
                        preventDismiss: isSaving || (isDirty && !showDiscardConfirm && !pendingDismiss),
                        onAttempt: { if !isSaving { showDiscardConfirm = true } }
                    )
                }
                .navigationTitle("New Item")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar { toolbar }
                .task {
                    await Task.yield()
                    guard !Task.isCancelled else { return }
                    bridge.focusTitle()
                }
                .onAppear {
                    if pasteOnOpen && !didPasteOnOpen {
                        didPasteOnOpen = true
                        pasteIntoDraft()
                    }
                }
                .overlay(alignment: .bottom) {
                    if let formatSession {
                        MarkdownFormatPanelOverlay(session: formatSession) {
                            withFormAnimation { self.formatSession = nil }
                        }
                        .transition(.move(edge: .bottom).combined(with: .opacity))
                    }
                }
                .sheet(isPresented: $showRepeatCustom) {
                    CustomRepeatSheet(initialRRule: draft.customRRule, startDate: draft.due) { rule in
                        draft.customRRule = rule
                        draft.repeatPreset = .custom
                    }
                }
                .sheet(isPresented: $showEarlyCustom) {
                    EarlyReminderCustomSheet(
                        initialValue: draft.customEarly?.value ?? 5,
                        initialUnit: draft.customEarly?.unit ?? .minute
                    ) { value, unit in
                        draft.customEarly = EarlyReminder(value: value, unit: unit)
                        draft.earlyPreset = .custom
                    }
                }
                .sheet(isPresented: $showTimeZonePicker) {
                    TimeZonePickerSheet(identifier: $draft.dueTimeZone)
                }
                .sheet(isPresented: $showSectionPicker) {
                    SectionPickerSheet(store: store, listId: draft.listId, section: $draft.section)
                        .tint(.primary)
                }
        }
        .presentationDetents([.large])
        .presentationDragIndicator(.hidden)
        .alert("Replace this draft?", isPresented: $confirmReplacement) {
            Button("Replace", role: .destructive, action: pasteIntoDraft)
                .accessibilityIdentifier("quickcapture.paste.replace")
            Button("Cancel", role: .cancel) {}
                .accessibilityIdentifier("quickcapture.paste.cancel")
        } message: {
            Text("Pasting a copied item will replace your unsaved changes.")
        }
        .alert("Couldn’t Add Item", isPresented: $showSaveError) {
            Button("OK", role: .cancel) { saveErrorMessage = "" }
                .accessibilityIdentifier("quickcapture.persistence.error.dismiss")
        } message: {
            Text(saveErrorMessage)
        }
    }

    @ToolbarContentBuilder
    private var toolbar: some ToolbarContent {
        ToolbarItem(placement: .topBarLeading) {
            Button {
                if isDirty { showDiscardConfirm = true }
                else { dismiss() }
            } label: {
                Image(systemName: "xmark").accessibilityLabel("Cancel")
            }
            .tint(.primary)
            .disabled(isSaving)
            .accessibilityIdentifier("quickcapture.cancel")
            .popover(isPresented: $showDiscardConfirm) {
                QuickCaptureDiscardPopover(
                    title: "Are you sure you want to discard this new item?",
                    onDiscard: discardChanges
                )
            }
        }
        if ItemClipboard.shared.canPaste {
            ToolbarItem(placement: .topBarTrailing) {
                Button("Paste", systemImage: "doc.on.clipboard") {
                    if isDirty { confirmReplacement = true }
                    else { pasteIntoDraft() }
                }
                .accessibilityIdentifier("quickcapture.paste")
                .disabled(isSaving)
            }
        }
        ToolbarItem(placement: .topBarTrailing) {
            Button {
                add(openCreatedItem: true)
            } label: {
                Image(systemName: "text.document")
                    .fontWeight(.semibold)
                    .accessibilityLabel("Add and Open")
            }
            .tint(ListsTokens.documentAccent)
            .disabled(draft.saveTitle.isEmpty || isSaving)
            .accessibilityIdentifier("quickcapture.save.and.open.notes")
        }
        ToolbarSpacer(.fixed, placement: .topBarTrailing)
        ToolbarItem(placement: .topBarTrailing) {
            Button {
                add(openCreatedItem: false)
            } label: {
                Image(systemName: "checkmark")
                    .fontWeight(.semibold)
                    .foregroundStyle(.white)
                    .accessibilityLabel("Add")
            }
            .buttonStyle(.borderedProminent)
            .buttonBorderShape(.circle)
            .tint(ListsTokens.accent)
            .disabled(draft.saveTitle.isEmpty || isSaving)
            .accessibilityIdentifier("quickcapture.save")
        }
    }

    private var form: some View {
        Form {
            QuickCaptureTitleSection(
                draft: $draft,
                bridge: bridge,
                onBeginTitle: dismissFormatPanel,
                onFormat: { session in withFormAnimation { formatSession = session } }
            )

            if draft.selectedType == .event || draft.hasDate || showsDetails {
                schedule
            } else if draft.selectedType == .task {
                QuickCaptureReminderMenu { date in
                    withFormAnimation {
                        draft.remind(at: date)
                        expandedPicker = .none
                    }
                } onChooseDate: { withReminder in
                    endEditing()
                    withFormAnimation {
                        if withReminder { draft.setReminderEnabled(true) }
                        else { draft.setDateEnabled(true) }
                        expandedPicker = .date
                    }
                }
            }
            if draft.hasScheduledDate && (showsDetails || draft.repeatPreset != .never || draft.earlyPreset != .none) {
                repeats
            }

            Section {
                DetailFormListMenuRow(
                    lists: activeLists,
                    selectedListId: draft.listId,
                    selectedList: selectedList
                ) { list in
                    if draft.listId != list.id {
                        draft.listId = list.id
                        draft.section = nil
                    }
                }
                .accessibilityIdentifier("quickcapture.list")
                Button {
                    endEditing()
                    withFormAnimation {
                        expandedPicker = .none
                        showsDetails.toggle()
                    }
                } label: {
                    HStack {
                        DetailFormRowLabel(
                            title: "Details",
                            subtitle: showsDetails ? nil : summary,
                            systemImage: "slider.horizontal.3"
                        )
                        Spacer()
                        Image(systemName: "chevron.right")
                            .font(.footnote.weight(.semibold))
                            .rotationEffect(.degrees(showsDetails ? 90 : 0))
                            .foregroundStyle(.tertiary)
                            .accessibilityHidden(true)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityValue(showsDetails ? "Expanded" : "Collapsed")
                .accessibilityIdentifier("quickcapture.details")
            }
            if showsDetails {
                QuickCaptureDetailsSection(
                    showsCompletable: draft.selectedType == .event,
                    completable: $draft.completable,
                    flagged: $draft.flagged,
                    priority: $draft.priority,
                    tags: $draft.tags,
                    section: $draft.section,
                    sectionDisplayName: sectionDisplayName,
                    onShowSectionPicker: { showSectionPicker = true }
                )
            }
        }
        .listSectionSpacing(.compact)
        .scrollDismissesKeyboard(.interactively)
        .scrollContentBackground(.hidden)
        .background(Color(.systemGroupedBackground))
    }

    private var schedule: some View {
        QuickCaptureDateAndTimeSection(
            selectedType: draft.selectedType,
            due: Binding(get: { draft.due }, set: { draft.moveStart(to: $0) }),
            endDate: Binding(get: { draft.endDate }, set: { end in
                draft.endDate = max(end, draft.due.addingTimeInterval(60))
                draft.keepEventSchedule()
            }),
            allDay: Binding(get: { draft.allDay }, set: { draft.setEventAllDay($0) }),
            expanded: showsDetails,
            reminderSubtitle: draft.reminderSubtitle,
            pastReminder: draft.hasReminder && NotificationScheduler.singleReminderFireDate(for: draft.makeItem()) == nil,
            hasDate: Binding(get: { draft.hasDate }, set: { enabled in
                changePicker(enabled ? .date : .none) { draft.setDateEnabled(enabled) }
            }),
            hasTime: Binding(get: { draft.hasTime }, set: { enabled in
                changePicker(enabled ? .time : .none) { draft.setTimeEnabled(enabled) }
            }),
            hasReminder: Binding(get: { draft.hasReminder }, set: { enabled in
                let pickTime = enabled && !draft.hasScheduledDate
                changePicker(pickTime ? .time : .none) { draft.setReminderEnabled(enabled) }
            }),
            hasAlarm: Binding(get: { draft.hasAlarm }, set: { enabled in
                changePicker(enabled && draft.selectedType != .event ? .time : .none) {
                    draft.setAlarmEnabled(enabled)
                }
            }),
            datePickerExpanded: expandedPicker == .date,
            timePickerExpanded: expandedPicker == .time,
            dateSubtitle: ScheduleFormatting.relativeDateSubtitle(for: draft.due),
            timeSubtitle: ScheduleFormatting.timeSubtitle(for: draft.due),
            timeZoneLabel: TimeZoneLabel.display(for: draft.dueTimeZone),
            onToggleDatePicker: { changePicker(expandedPicker == .date ? .none : .date) {} },
            onToggleTimePicker: { changePicker(expandedPicker == .time ? .none : .time) {} },
            onShowTimeZonePicker: { showTimeZonePicker = true }
        )
    }

    private var repeats: some View {
        QuickCaptureRepeatAndEarlySection(
            repeatPresets: RepeatPreset.taskOptions,
            repeatPreset: $draft.repeatPreset,
            repeatDisplay: currentRepeatDisplay,
            endRepeatOn: $draft.endRepeatOn,
            endRepeatDate: $draft.endRepeatDate,
            endRepeatSubtitle: ScheduleFormatting.longDate(draft.endRepeatDate),
            hasReminder: draft.hasReminder,
            earlyPreset: $draft.earlyPreset,
            earlyDisplay: currentEarlyDisplay,
            onShowRepeatCustom: { showRepeatCustom = true },
            onShowEarlyCustom: { showEarlyCustom = true }
        )
        .onChange(of: draft.repeatPreset) { _, preset in
            if preset == .never { draft.endRepeatOn = false }
            else if draft.selectedType == .event { draft.keepEventSchedule() }
        }
    }

    private var activeLists: [ItemList] {
        store.lists.filter { $0.deletedAt == nil }.sorted { $0.position < $1.position }
    }

    private var selectedList: ItemList? {
        store.lists.first { $0.id == draft.listId }
    }

    private func sectionDisplayName(_ value: String) -> String? {
        if let match = selectedList?.sections.first(where: { $0.id.uuidString == value }) {
            return match.name
        }
        return UUID(uuidString: value) == nil ? value : nil
    }

    private var summary: String? {
        var fields: [String] = []
        if let section = draft.section.flatMap(sectionDisplayName) { fields.append(section) }
        if draft.flagged { fields.append("Flagged") }
        if draft.priority != .none { fields.append(draft.priority.rawValue.capitalized + " priority") }
        if draft.completable && draft.selectedType == .event { fields.append("Completable") }
        fields += draft.tags.map { "#" + $0 }
        return fields.isEmpty ? nil : fields.joined(separator: " · ")
    }

    private var currentRepeatDisplay: String {
        if draft.repeatPreset == .custom {
            return draft.customRRule.flatMap { RecurrenceRule.parse($0)?.shortLabel } ?? "Custom"
        }
        return draft.repeatPreset.displayName
    }

    private var currentEarlyDisplay: String {
        if draft.earlyPreset == .custom {
            return CustomEarlyReminder.displayName(for: draft.customEarly)
        }
        return draft.earlyPreset.displayName
    }

    private func changePicker(_ picker: ExpandedPicker, update: () -> Void) {
        if picker != .none { endEditing() }
        withFormAnimation {
            update()
            expandedPicker = picker
        }
    }

    private func dismissFormatPanel() {
        formatSession?.restoreKeyboard(refocusesTextView: false)
        formatSession = nil
    }

    private func endEditing() {
        dismissFormatPanel()
        bridge.endEditing()
    }

    private func discardChanges() {
        guard !isSaving else { return }
        showDiscardConfirm = false
        pendingDismiss = true
        DispatchQueue.main.async { dismiss() }
    }

    private func withFormAnimation(_ updates: () -> Void) {
        withAnimation(reduceMotion ? nil : .smooth, updates)
    }

    private func pasteIntoDraft() {
        do {
            let payload = try ItemClipboard.shared.read()
            let originals = try payload.items()
            let copies = ItemClipboard.copies(originals, destination: .init(
                listId: draft.listId, section: draft.section, schedule: initialSchedule
            ))
            guard let item = copies.first else { return }
            clipboardPayload = payload
            draft = .pasted(item)
            expandedPicker = .none
        } catch {
            saveErrorMessage = error.localizedDescription
            showSaveError = true
        }
    }

    private func add(openCreatedItem: Bool) {
        guard !isSaving, !draft.saveTitle.isEmpty else { return }
        let item = draft.makeItem()
        isSaving = true
        showSaveError = false

        Task {
            do {
                var savedItem = item
                if let clipboardPayload {
                    savedItem = try await ItemClipboard.shared.paste(clipboardPayload,
                        into: .init(listId: item.listId, section: item.section), store: store, editedRoot: item)
                } else { try await store.add(item) }
                pendingDismiss = true
                isSaving = false
                dismiss()

                // Hand the item over once the sheet has finished
                // closing (`onDisappear`): presenting the document
                // while this sheet is still animating out is silently
                // dropped by SwiftUI, so a fixed delay was unreliable.
                if openCreatedItem { itemToOpenAfterDismiss = savedItem }
            } catch {
                saveErrorMessage = error.localizedDescription
                isSaving = false
                showSaveError = true
            }
        }
    }
}
