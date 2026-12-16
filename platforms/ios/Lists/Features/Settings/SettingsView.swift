import SwiftUI
import UIKit

/// Settings root for appearance, built-in plugins, notifications, data, and about.
/// Local maintenance tools open detail screens; unavailable features stay out of app UI.
struct SettingsView: View {
    let store: ItemStore
    @Bindable var autoListPrefs: AutoListPreferences
    @Bindable var listViewPrefs: ListViewPreferences
    @Bindable var calendarPreferences: CalendarPreferences
    private let reminderDefaults: UserDefaults
    private let notificationStatusProvider: () async -> NotificationDeliveryStatus
    private let requestNotificationAuthorization: () async -> Bool

    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL
    @Environment(\.scenePhase) private var scenePhase
    @State private var defaultReminderTime: Date
    @State private var notificationStatus: NotificationDeliveryStatus = .notDetermined
    @State private var isRebuildingLibrary = false
    @State private var isLoadingSampleLibrary = false
    @State private var showingWeekendConfirmation = false
    @State private var showingSampleLibraryConfirmation = false
    @State private var sampleLibraryError: String?

    init(
        store: ItemStore,
        autoListPrefs: AutoListPreferences,
        listViewPrefs: ListViewPreferences,
        calendarPreferences: CalendarPreferences,
        reminderDefaults: UserDefaults = .standard
    ) {
        self.init(
            store: store,
            autoListPrefs: autoListPrefs,
            listViewPrefs: listViewPrefs,
            calendarPreferences: calendarPreferences,
            reminderDefaults: reminderDefaults,
            notificationStatusProvider: Self.currentNotificationStatus,
            requestNotificationAuthorization: Self.requestNotifications
        )
    }

    init(
        store: ItemStore,
        autoListPrefs: AutoListPreferences,
        listViewPrefs: ListViewPreferences,
        calendarPreferences: CalendarPreferences,
        reminderDefaults: UserDefaults = .standard,
        notificationStatusProvider: @escaping () async -> NotificationDeliveryStatus,
        requestNotificationAuthorization: @escaping () async -> Bool
    ) {
        self.store = store
        self.autoListPrefs = autoListPrefs
        self.listViewPrefs = listViewPrefs
        self.calendarPreferences = calendarPreferences
        self.reminderDefaults = reminderDefaults
        self.notificationStatusProvider = notificationStatusProvider
        self.requestNotificationAuthorization = requestNotificationAuthorization
        _defaultReminderTime = State(
            initialValue: ReminderPreferences.defaultTime(defaults: reminderDefaults)
        )
    }

    var body: some View {
        NavigationStack {
            settingsForm {
                listsSection
                calendarSection
                notificationsSection
                dataSection
                aboutSection
            }
            .navigationTitle("Settings")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        dismiss()
                    } label: {
                        Image(systemName: "xmark")
                    }
                    .disabled(isMaintenanceRunning)
                    .accessibilityLabel("Close")
                    .accessibilityIdentifier("settings.close")
                }
            }
            .navigationDestination(for: SettingsDestination.self) { dest in
                destination(for: dest)
            }
            .task {
                await refreshNotificationStatus()
            }
            .onChange(of: scenePhase) { _, phase in
                if phase == .active {
                    Task { await refreshNotificationStatus() }
                }
            }
            .alert("Add Sample Lists?", isPresented: $showingWeekendConfirmation) {
                Button("Add Lists") {
                    isLoadingSampleLibrary = true
                    Task {
                        defer { isLoadingSampleLibrary = false }
                        do {
                            try await SampleData.addWeekendSamples(to: store)
                            dismiss()
                        } catch { sampleLibraryError = error.localizedDescription }
                    }
                }.accessibilityIdentifier("settings.samples.confirm")
                Button("Cancel", role: .cancel) {}.accessibilityIdentifier("settings.samples.cancel")
            } message: {
                Text("Adds fresh copies of Packing list and Weekend away. Your existing lists stay in place.")
            }
            .alert("Replace Library with Sample Data?", isPresented: $showingSampleLibraryConfirmation) {
                Button("Replace with Everyday", role: .destructive) {
                    loadSampleLibrary(everyday: true)
                }.accessibilityIdentifier("settings.samples.everyday")
                Button("Replace with Full Demo", role: .destructive) {
                    loadSampleLibrary()
                }
                Button("Cancel", role: .cancel) { }
            } message: {
                Text("Both options permanently replace every list and item on this device. Everyday includes only Inbox, Groceries and Home. Export your library first to keep a copy.")
            }
            .alert("Couldn’t Load Sample Data", isPresented: sampleLibraryErrorBinding) {
                Button("OK", role: .cancel) { }
            } message: {
                Text(sampleLibraryError ?? "The library could not be replaced.")
            }
        }
        .interactiveDismissDisabled(isMaintenanceRunning)
    }

    private func settingsForm<Content: View>(
        @ViewBuilder content: () -> Content
    ) -> some View {
        Form {
            content()
        }
    }

    // MARK: - Sections

    private var listsSection: some View {
        SettingsSection(title: "Lists") {
            SettingsToggleRow(icon: "number",
                              label: "Show Counts on Pinned Lists",
                              isOn: $autoListPrefs.showTileCounts)
                .accessibilityIdentifier("settings.showTileCounts")
            if UIDevice.current.userInterfaceIdiom == .phone {
                TitleTapSettings()
            }
            DefaultNewItemTypeRow(
                selection: $autoListPrefs.defaultNewItemType
            )
                .accessibilityIdentifier("settings.defaultNewItemType")
            DefaultCaptureListRow(
                lists: store.lists,
                selection: $autoListPrefs.defaultCaptureListId
            )
            .accessibilityIdentifier("settings.defaultCaptureList")
            SettingsNavigationRow(destination: SettingsDestination.shortcuts, icon: "square.stack.3d.up",
                                  label: "Siri & Widgets")
                .accessibilityIdentifier("settings.shortcuts")
        }
    }

    private var calendarSection: some View {
        SettingsSection(title: "Calendar") {
            SettingsNavigationRow(
                destination: SettingsDestination.calendar,
                icon: "calendar",
                label: "Calendar",
                value: calendarPreferences.recurrenceVisibility == .nextOccurrence
                    ? "Next only"
                    : "Visible range"
            )
            .accessibilityIdentifier("settings.calendar")
        }
    }





    private var notificationsSection: some View {
        SettingsSection(title: "Notifications") {
            notificationPermissionRow
            defaultReminderTimeRow
                .accessibilityIdentifier("settings.defaultReminderTime")
        }
    }

    private var notificationPermissionRow: some View {
        let display = Self.notificationPermissionDisplay(for: notificationStatus)
        return SettingsActionValueRow(
            icon: "bell",
            label: "Permission",
            value: display.text,
            isAction: display.canRequest || display.opensSettings
        ) {
            if display.canRequest {
                Task {
                    _ = await requestNotificationAuthorization()
                    await refreshNotificationStatus()
                }
            } else if display.opensSettings,
                      let url = URL(string: UIApplication.openNotificationSettingsURLString) {
                openURL(url)
            }
        }
        .accessibilityIdentifier("settings.notificationsPermission")
    }

    private var defaultReminderTimeRow: some View {
        SettingsDatePickerRow(
            icon: "clock",
            label: "Default reminder time",
            selection: Binding(
                get: { defaultReminderTime },
                set: { newValue in
                    defaultReminderTime = newValue
                    ReminderPreferences.setDefaultTime(newValue, defaults: reminderDefaults)
                    store.reminderPreferencesChanged()
                }
            )
        )
        .accessibilityIdentifier("settings.defaultReminderTime.picker")
    }

    private var dataSection: some View {
        SettingsSection(title: "Data") {
            SettingsNavigationRow(destination: SettingsDestination.exportLibrary,
                                  icon: "arrow.up.arrow.down",
                                  label: "Library transfer")
                .accessibilityIdentifier("settings.exportLibrary")
            SettingsNavigationRow(destination: SettingsDestination.rebuildCache,
                                  icon: "arrow.clockwise",
                                  label: "Repair library")
                .accessibilityIdentifier("settings.rebuildCache")
            if UIDevice.current.userInterfaceIdiom == .phone {
                SettingsActionValueRow(icon: "suitcase.fill", label: "Add Sample Lists",
                                       value: isLoadingSampleLibrary ? "Adding…" : "Add",
                                       isAction: !isMaintenanceRunning) { showingWeekendConfirmation = true }
                    .disabled(isMaintenanceRunning)
                    .accessibilityIdentifier("settings.samples.add")
            }
            // Developer tool: replaces the whole library, so it stays out of
            // release builds.
            #if DEBUG
            SettingsActionValueRow(
                icon: "shippingbox.fill",
                label: "Replace Library (Debug)",
                value: isLoadingSampleLibrary ? "Loading…" : "Load",
                isAction: !isMaintenanceRunning
            ) {
                showingSampleLibraryConfirmation = true
            }
            .disabled(isMaintenanceRunning)
            .accessibilityHint("Replaces all lists and items on this device after confirmation")
            .accessibilityIdentifier("settings.loadSampleLibrary")
            #endif
        }
    }

    private var aboutSection: some View {
        SettingsSection(title: "About") {
            SettingsValueRow(icon: "app.badge",
                             label: "Version", value: appVersion)
                .accessibilityIdentifier("settings.version")
            SettingsValueRow(icon: "doc.plaintext",
                             label: "License", value: "AGPL-3.0-or-later")
                .accessibilityIdentifier("settings.license")
            SettingsValueRow(icon: "person",
                             label: "Made by", value: "Saxon Bobart")
                .accessibilityIdentifier("settings.madeBy")
        }
    }

    // MARK: - Destinations

    @ViewBuilder
    private func destination(for dest: SettingsDestination) -> some View {
        switch dest {
        case .shortcuts:
            ShortcutsSettingsView()
        case .calendar:
            CalendarSettingsView(store: store, preferences: calendarPreferences)
        case .exportLibrary:
            ExportLibraryView(store: store)
        case .rebuildCache:
            RebuildLibraryView(store: store, isRebuilding: $isRebuildingLibrary)
        }
    }





    // MARK: - Computed

    private var appVersion: String {
        let info = Bundle.main.infoDictionary
        let v = info?["CFBundleShortVersionString"] as? String ?? "?"
        let b = info?["CFBundleVersion"] as? String ?? "?"
        return "\(v) (\(b))"
    }

    private var isMaintenanceRunning: Bool {
        isRebuildingLibrary || isLoadingSampleLibrary || store.isReloadingFromDisk
    }

    private var sampleLibraryErrorBinding: Binding<Bool> {
        Binding(
            get: { sampleLibraryError != nil },
            set: { if !$0 { sampleLibraryError = nil } }
        )
    }

    private func loadSampleLibrary(everyday: Bool = false) {
        guard !isMaintenanceRunning else { return }
        isLoadingSampleLibrary = true
        Task {
            do {
                try await store.replaceWithSampleData(everyday: everyday)
                if !everyday { SampleData.applyPresentationDefaults(to: listViewPrefs) }
                dismiss()
            } catch {
                sampleLibraryError = error.localizedDescription
            }
            isLoadingSampleLibrary = false
        }
    }



    private func refreshNotificationStatus() async {
        let previous = notificationStatus
        notificationStatus = await notificationStatusProvider()
        if notificationStatus != previous && notificationStatus != .denied && notificationStatus != .notDetermined {
            store.reminderPreferencesChanged()
        }
    }



    nonisolated static func notificationPermissionDisplay(
        for status: NotificationDeliveryStatus
    ) -> (text: String, canRequest: Bool, opensSettings: Bool) {
        switch status {
        case .notDetermined:
            return ("Request", true, false)
        case .denied:
            return ("Off", false, true)
        case .quiet:
            return ("Quiet", false, true)
        case .summarized:
            return ("Summary", false, true)
        case .enabled:
            return ("On", false, false)
        }
    }

    nonisolated private static func currentNotificationStatus() async -> NotificationDeliveryStatus {
        await NotificationScheduler.shared.deliveryStatus()
    }

    nonisolated private static func requestNotifications() async -> Bool {
        await NotificationScheduler.shared.requestAuthorizationIfNeeded()
    }
}

enum SettingsDestination: Hashable, Sendable {
    case shortcuts
    case calendar
    case exportLibrary
    case rebuildCache
}
