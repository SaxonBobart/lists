import SwiftUI

/// One draft survives type changes. On iPhone the destination and schedule
/// stay directly editable alongside the list’s custom properties.
struct QuickCaptureSheet: View {
    let store: ItemStore
    let initialSchedule: CalendarCaptureSchedule?
    let onOpenCreatedItem: (Item) -> Void

    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var bridge = DocumentFocusBridge()
    @State private var editingSession = CaptureEditingSession()
    @State private var keyboardVisible = false
    @State private var fittedHeight: CGFloat = 0
    @State private var expanded = false
    private var compactHeight: PresentationDetent {
        fittedHeight > 0 ? .height(fittedHeight) : .medium
    }
    private var captureHeights: Set<PresentationDetent> {
        guard phoneProperties else { return [.large] }
        if keyboardVisible && !expanded { return [compactHeight] }
        return [compactHeight, .large]
    }
    private var selectedHeight: Binding<PresentationDetent> {
        Binding(get: { !phoneProperties || expanded ? .large : compactHeight },
                set: { expanded = $0 == .large && !keyboardVisible })
    }
    @State private var focusedOnce = false
    @State private var formatSession: MarkdownFormatPanelSession?

    private let pasteOnOpen: Bool
    private let offersSchedulePresets: Bool
    @State private var didPasteOnOpen = false
    @State private var confirmReplacement = false
    @State private var clipboardPayload: ItemClipboardPayload?
    @State private var draft: QuickCaptureDraft
    @State private var initialDraft: QuickCaptureDraft
    @State private var showsDetails = false
    @State private var quickSchedule = false
    @State private var tagFocusToken = 0
    @State private var parkedProperties: [String: [DatabaseInlineEntry.Property]] = [:]
    @State private var pastedRoot: Item?
    private var phoneProperties: Bool { UIDevice.current.userInterfaceIdiom == .phone }

    @State private var listFields: [DatabaseField] = []
    private var destinationFields: [DatabaseField] {
        pastedRoot?.hasCustomPropertyStorageConflict == true ? [] : listFields
    }

    @State private var expandedPicker: SchedulePicker = .none
    @State private var showsSchedule = false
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
        initialSmartList: SmartList? = nil,
        initialView: DatabaseView? = nil,
        pasteOnOpen: Bool = false,
        onOpenCreatedItem: @escaping (Item) -> Void = { _ in }
    ) {
        self.store = store
        self.pasteOnOpen = pasteOnOpen
        offersSchedulePresets = initialSchedule == nil && initialView == nil
            && (initialSmartList == .reminders || initialSmartList == .alarms || initialSmartList == .today || initialSmartList == .scheduled)
        self.onOpenCreatedItem = onOpenCreatedItem
        let initial: QuickCaptureDraft
        if let initialView, let list = store.lists.first(where: { $0.id == defaultListId }) {
            initial = .forView(initialView, list: list, fields: store.databaseFields(in: list),
                defaultType: defaultNewItemType, section: defaultSection, schedule: initialSchedule)
        } else {
            initial = .newItem(type: defaultNewItemType, listID: defaultListId,
                section: defaultSection, schedule: initialSchedule, smartList: initialSmartList)
        }
        self.initialSchedule = initial.hasDate ? initialSchedule : nil
        _draft = State(initialValue: initial)
        _initialDraft = State(initialValue: initial)
    }

    private var isBusy: Bool { isSaving || editingSession.transfer != nil }
    private var isDirty: Bool {
        draft.hasChanges(from: initialDraft) || parkedProperties.values.contains { !$0.isEmpty }
    }

    var body: some View {
        NavigationStack {
            form
                .onDisappear {
                    guard let item = itemToOpenAfterDismiss else { return }
                    itemToOpenAfterDismiss = nil
                    onOpenCreatedItem(item)
                }
                .disabled(isBusy)
                .safeAreaInset(edge: .top, spacing: 0) {
                    QuickCaptureTypePicker(selection: Binding(
                        get: { draft.selectedType },
                        set: { type in
                            expandedPicker = .none
                            showsSchedule = false
                            draft.selectType(type)
                        }
                    ))
                    .floatingSurface(in: Capsule())
                    .padding(.horizontal, 16)
                    .padding(.vertical, 8)
                    .disabled(isBusy)
                }
                .background {
                    SheetDismissInterceptor(
                        preventDismiss: isBusy || (isDirty && !showDiscardConfirm && !pendingDismiss),
                        onAttempt: { if !isBusy { showDiscardConfirm = true } }
                    )
                }
                #if os(visionOS)
                .modifier(SpatialEditingTools(bridge: bridge, showingFormat: formatSession != nil))
                #endif
                .navigationTitle("New Item")
                .navigationBarTitleDisplayMode(.inline)
                #if targetEnvironment(macCatalyst)
                .modifier(MacEditorCommands(editor: bridge, capture: true))
                .safeAreaInset(edge: .bottom, spacing: 0) { macActions }
                #else
                .toolbar { toolbar }
                #endif
                .task {
                    // Focusing on presentation raises the keyboard and covers the list
                    // before the phone's half-height sheet can settle.
                    guard !phoneProperties else { return }
                    await Task.yield()
                    #if targetEnvironment(macCatalyst)
                    // A Mac sheet has its own window. The title may be
                    // registered before that window can accept key events.
                    for _ in 0..<50 {
                        guard !Task.isCancelled, !focusedOnce, !bridge.isEditingDocument else { return }
                        if bridge.titleView?.window?.isKeyWindow == true { break }
                        try? await Task.sleep(for: .milliseconds(20))
                    }
                    guard !bridge.isEditingDocument else { return }
                    #endif
                    guard !Task.isCancelled, !focusedOnce else { return }
                    focusedOnce = true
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
                .sheet(isPresented: $quickSchedule) {
                    InlineDateTimePopover(capture: $draft, store: store)
                }
                .sheet(isPresented: $showSectionPicker) {
                    SectionPickerSheet(store: store, listId: draft.listId, section: $draft.section)
                        .tint(ListsTokens.neutralControlTint)
                }
        }
        .modifier(CaptureEditingTools(draft: $draft, session: editingSession, bridge: bridge, store: store))
        #if targetEnvironment(macCatalyst)
        .frame(idealWidth: 520, idealHeight: 560)
        .presentationSizing(.fitted)
        #else
        .presentationDetents(captureHeights, selection: selectedHeight)
        .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillShowNotification)) { _ in
            keyboardVisible = true
        }
        .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillHideNotification)) { _ in
            keyboardVisible = false
        }
        .presentationDragIndicator(phoneProperties ? .visible : .hidden)
        #endif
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

    #if targetEnvironment(macCatalyst)
    /// Keep confirmation in the sheet, separate from the main window's
    /// navigation toolbar. Return by itself remains available to the editor.
    private var macActions: some View {
        VStack(spacing: 0) {
            Divider()
            HStack(spacing: 10) {
                if ItemClipboard.shared.canPaste {
                    Button("Paste", systemImage: "doc.on.clipboard", action: requestPaste)
                        .accessibilityIdentifier("quickcapture.paste")
                }
                Spacer()
                Button("Cancel", action: requestClose)
                    .keyboardShortcut(.cancelAction)
                    .accessibilityIdentifier("quickcapture.cancel")
                Button("Add and Open") { add(openCreatedItem: true) }
                    .keyboardShortcut(.return, modifiers: [.command, .shift])
                    .disabled(draft.saveTitle.isEmpty)
                    .accessibilityIdentifier("quickcapture.save.and.open.notes")
                Button("Add") { add(openCreatedItem: false) }
                    .keyboardShortcut(.return, modifiers: .command)
                    .buttonStyle(.borderedProminent)
                    .tint(ListsTokens.accent)
                    .disabled(draft.saveTitle.isEmpty)
                    .accessibilityIdentifier("quickcapture.save")
            }
            .controlSize(.large)
            .disabled(isBusy)
            .padding(.horizontal, 20)
            .padding(.vertical, 14)
        }
        .background(.bar)
        .confirmationDialog("Discard this new item?", isPresented: $showDiscardConfirm, titleVisibility: .visible) {
            Button("Discard Changes", role: .destructive, action: discardChanges)
                .accessibilityIdentifier("quickcapture.discard")
            Button("Keep Editing", role: .cancel) {}
                .accessibilityIdentifier("quickcapture.keep")
        }
    }
    #endif

    private func requestClose() {
        guard !isBusy else { return }
        if isDirty { showDiscardConfirm = true }
        else { dismiss() }
    }

    private func requestPaste() {
        if isDirty { confirmReplacement = true }
        else { pasteIntoDraft() }
    }

    @ToolbarContentBuilder
    private var toolbar: some ToolbarContent {
        ToolbarItem(placement: .topBarLeading) {
            Button(action: requestClose) {
                Image(systemName: "xmark").accessibilityLabel("Cancel")
            }
            .tint(ListsTokens.neutralControlTint)
            .disabled(isBusy)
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
                Button("Paste", systemImage: "doc.on.clipboard", action: requestPaste)
                .accessibilityIdentifier("quickcapture.paste")
                .disabled(isBusy)
            }
        }
        if !phoneProperties {
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    add(openCreatedItem: true)
                } label: {
                    Image(systemName: "text.document")
                        .fontWeight(.semibold)
                        .accessibilityLabel("Add and Open")
                }
                .tint(ListsTokens.documentAccent)
                .disabled(draft.saveTitle.isEmpty || isBusy)
                .accessibilityIdentifier("quickcapture.save.and.open.notes")
            }
        }
        #if !os(visionOS)
        ToolbarSpacer(.fixed, placement: .topBarTrailing)
        #endif
        ToolbarItem(placement: .topBarTrailing) {
            saveControl
                .buttonStyle(.borderedProminent)
                .buttonBorderShape(.circle)
                .tint(ListsTokens.accent)
                .disabled(draft.saveTitle.isEmpty || isBusy)
        }
    }

    @ViewBuilder private var saveControl: some View {
        let checkmark = Image(systemName: "checkmark")
            .fontWeight(.semibold)
            .foregroundStyle(.white)
        if phoneProperties {
            Menu {
                Button("Add", systemImage: "checkmark") { add(openCreatedItem: false) }
                    .accessibilityIdentifier("quickcapture.save")
                Button("Add and Open", systemImage: "text.document") { add(openCreatedItem: true) }
                    .accessibilityIdentifier("quickcapture.save.and.open.notes")
            } label: {
                checkmark.accessibilityLabel("Add Item")
            }
            .accessibilityIdentifier("quickcapture.save.menu")
        } else {
            Button { add(openCreatedItem: false) } label: {
                checkmark.accessibilityLabel("Add")
            }
            .accessibilityIdentifier("quickcapture.save")
        }
    }

    private var form: some View {
        Form {
            QuickCaptureTitleSection(
                draft: $draft,
                bridge: bridge,
                session: editingSession,
                tagFocusToken: $tagFocusToken,
                onEditSchedule: { endEditing(); quickSchedule = true },
                onBeginTitle: dismissFormatPanel,
                onFormat: { session in withFormAnimation { formatSession = session } }
            )

            if !phoneProperties && !draft.viewProperties.isEmpty {
                QuickCaptureViewDefaults(values: $draft.viewProperties, endEditing: endEditing)
            }

            if !phoneProperties {
                if draft.selectedType == .event || showsDetails || showsSchedule {
                    ItemScheduleFields(store: store, draft: $draft, expandedPicker: $expandedPicker,
                                       showsDetails: showsDetails, idPrefix: "quickcapture", endEditing: endEditing)
                } else if draft.hasDate {
                    scheduleSummary
                } else if draft.selectedType == .task {
                    Section { reminderMenu() }
                }
            }

            Section {
                if phoneProperties {
                    ViewThatFits(in: .horizontal) {
                        HStack(spacing: 0) {
                            destinationMenu
                            HStack(spacing: 0) { quickPropertyActions }
                                .fixedSize(horizontal: true, vertical: false)
                        }
                        VStack(alignment: .leading, spacing: 0) {
                            destinationMenu
                            HStack(spacing: 0) { quickPropertyActions }
                        }
                    }
                    .listRowInsets(EdgeInsets(top: 5, leading: 20, bottom: 5, trailing: 10))
                    if draft.selectedType == .event {
                        CaptureCompletableToggle(completable: $draft.completable)
                    }
                } else {
                    destinationMenu
                    detailsButton
                }
            } footer: {
                if phoneProperties, let name = draft.section.flatMap(sectionDisplayName) {
                    Label(name, systemImage: "square.dashed")
                }
            }
            if phoneProperties {
                if draft.hasReminder {
                    let item = draft.makeItem()
                    ReminderTimeline(fire: NotificationScheduler.effectiveFireDate(for: item)) { now in
                        if let schedule = ScheduleSummary(item, now: now) {
                            ScheduleDeliveryFooter(store: store, isAlarm: schedule.isAlarm,
                                                   pastReminder: schedule.isPastReminder, idPrefix: "quickcapture")
                                .font(.footnote).listRowBackground(Color.clear)
                        }
                    }
                }
            } else if showsDetails {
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
            if phoneProperties, !destinationFields.isEmpty {
                CaptureDestinationProperties(draft: $draft, fields: destinationFields,
                    source: pastedRoot, endEditing: endEditing)
                    .id(editingSession.id.uuidString + draft.listId)
            }
        }
        .listSectionSpacing(.compact)
        .contentMargins(.top, phoneProperties ? 4 : nil, for: .scrollContent)
        .contentMargins(.bottom, phoneProperties ? 0 : nil, for: .scrollContent)
        // The form's top inset includes navigation and the type picker.
        // The sheet accounts for the home indicator and keyboard separately.
        .onScrollGeometryChange(for: CGFloat.self) { geometry in
            ceil(geometry.contentSize.height + geometry.contentInsets.top)
        } action: { _, height in
            guard phoneProperties, height > 0 else { return }
            fittedHeight = height
        }
        // Resolve legacy fields once per destination, not on every keystroke.
        .onChange(of: draft.listId, initial: true) {
            guard phoneProperties else { return }
            listFields = selectedList.map { list in
                store.databaseFields(in: list).filter { $0.kind != nil }
            } ?? []
        }
        #if !os(visionOS)
        .scrollDismissesKeyboard(.interactively)
        #endif
        .scrollContentBackground(.hidden)
        .background(Color(.systemGroupedBackground))
    }

    private var destinationMenu: some View {
        DetailFormListMenuRow(
            lists: activeLists,
            selectedListId: draft.listId,
            selectedList: selectedList, compact: phoneProperties
        ) { list in
            guard draft.listId != list.id else { return }
            if phoneProperties {
                endEditing()
                draft.changeCaptureDestination(to: list.id, parked: &parkedProperties,
                    items: store.items, lists: store.lists, fileNames: store.documentFileNamesById)
            } else {
                draft.move(to: list.id, items: store.items, lists: store.lists, fileNames: store.documentFileNamesById)
            }
        }
        .accessibilityIdentifier("quickcapture.list")
    }

    private func toggleDetails() {
        endEditing()
        withFormAnimation {
            expandedPicker = .none
            showsSchedule = false
            showsDetails.toggle()
        }
    }

    private var detailsButton: some View {
        Button(action: toggleDetails) {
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

    @ViewBuilder private var quickPropertyActions: some View {
        Button {
            endEditing()
            showSectionPicker = true
        } label: {
            Image(systemName: "square.dashed")
                .foregroundStyle(draft.section == nil ? Color.secondary : Color.accentColor)
                .frame(minWidth: 44, maxWidth: .infinity, minHeight: 44).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Section")
        .accessibilityValue(draft.section.flatMap(sectionDisplayName) ?? "None")
        .accessibilityIdentifier("quickcapture.section")

        Button {
            endEditing()
            quickSchedule = true
        } label: {
            Image(systemName: draft.hasScheduledDate ? "calendar.badge.clock" : "calendar")
                .foregroundStyle(draft.hasScheduledDate ? Color.accentColor : Color.secondary)
                .frame(minWidth: 44, maxWidth: .infinity, minHeight: 44).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Date & Time")
        .accessibilityIdentifier("quickcapture.quick.date")

        Button {
            draft.flagged.toggle()
        } label: {
            Image(systemName: draft.flagged ? "flag.fill" : "flag")
                .foregroundStyle(draft.flagged ? Color.orange : Color.secondary)
                .frame(minWidth: 44, maxWidth: .infinity, minHeight: 44).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Flag")
        .accessibilityValue(draft.flagged ? "On" : "Off")
        .accessibilityIdentifier("quickcapture.quick.flag")
        Menu {
            Picker("Priority", selection: $draft.priority) {
                ForEach(Item.Priority.allCases, id: \.self) { priority in
                    Text(priority.displayName).tag(priority)
                        .accessibilityIdentifier("quickcapture.quick.priority." + priority.rawValue)
                }
            }
            .pickerStyle(.inline)
            .accessibilityIdentifier("quickcapture.quick.priority.picker")
        } label: {
            Image(systemName: draft.priority.glyph)
                .foregroundStyle(draft.priority.iconColor)
                .frame(minWidth: 44, maxWidth: .infinity, minHeight: 44).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Priority")
        .accessibilityValue(draft.priority.displayName)
        .accessibilityIdentifier("quickcapture.quick.priority")

        Button {
            endEditing()
            tagFocusToken += 1
        } label: {
            Image(systemName: "number")
                .foregroundStyle(draft.tags.isEmpty ? Color.secondary : Color.accentColor)
                .frame(minWidth: 44, maxWidth: .infinity, minHeight: 44).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Tags")
        .accessibilityIdentifier("quickcapture.quick.tags")
    }

    private var scheduleSummary: some View {
        let item = draft.makeItem()
        let fire = draft.hasReminder ? NotificationScheduler.effectiveFireDate(for: item) : nil
        return ReminderTimeline(fire: fire) { now in
            if let schedule = ScheduleSummary(item, now: now) {
                compactSchedule(schedule)
            }
        }
    }

    private func compactSchedule(_ schedule: ScheduleSummary) -> some View {
        Section {
            if offersSchedulePresets && clipboardPayload == nil && schedule.snooze == nil &&
                schedule.repeats == nil && draft.earlyPreset == .none && !schedule.isPastReminder &&
                draft.hasReminder == draft.hasTime {
                reminderMenu(summary: schedule)
            } else {
                ScheduleSummaryButton(summary: schedule, identifier: "quickcapture.schedule") {
                    endEditing()
                    withFormAnimation { showsSchedule = true }
                }
            }
        } footer: {
            if draft.hasReminder {
                ScheduleDeliveryFooter(store: store, isAlarm: schedule.isAlarm,
                                       pastReminder: schedule.isPastReminder, idPrefix: "quickcapture")
            }
        }
    }

    private func reminderMenu(summary: ScheduleSummary? = nil) -> some View {
        QuickCaptureReminderMenu(summary: summary) { date in
            withFormAnimation {
                draft.remind(at: date)
                expandedPicker = .none
            }
        } onChooseDate: { withReminder in
            endEditing()
            withFormAnimation {
                showsSchedule = true
                draft.prepareDatePicker(withReminder: withReminder)
                expandedPicker = .date
            }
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

    private func dismissFormatPanel() {
        formatSession?.restoreKeyboard(refocusesTextView: false)
        formatSession = nil
    }

    private func endEditing() {
        dismissFormatPanel()
        bridge.endEditing()
    }

    private func discardChanges() {
        guard !isBusy else { return }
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
            var next = QuickCaptureDraft.pasted(item, placement: initialDraft)
            if let source = originals.first, source.listId != item.listId {
                next.listId = source.listId
                next.move(to: item.listId, items: store.items, lists: store.lists, fileNames: store.documentFileNamesById)
                next.section = item.section
            }
            parkedProperties.removeAll()
            pastedRoot = item
            clipboardPayload = payload
            editingSession = CaptureEditingSession()
            draft = next
            showsSchedule = false
            expandedPicker = .none
        } catch {
            saveErrorMessage = error.localizedDescription
            showSaveError = true
        }
    }

    private func add(openCreatedItem: Bool) {
        guard !isBusy, !draft.saveTitle.isEmpty else { return }
        if phoneProperties, let invalid = draft.invalidCaptureField {
            saveErrorMessage = "Check the value for " + invalid.name + " before saving."
            showSaveError = true
            return
        }
        var item = draft.makeItem()
        item.id = editingSession.id
        isSaving = true
        showSaveError = false

        Task {
            do {
                var savedItem = item
                try await editingSession.attachments.importReferenced(in: item, store: store)
                if let clipboardPayload {
                    savedItem = try await ItemClipboard.shared.paste(clipboardPayload,
                        into: .init(listId: item.listId, section: item.section), store: store, editedRoot: item,
                        propertyEdits: draft.viewProperties)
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
