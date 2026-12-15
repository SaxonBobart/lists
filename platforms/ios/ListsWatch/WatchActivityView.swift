import SwiftUI

struct WatchActivityView: View {
    let library: WatchLibrary
    let queue: WatchOutbox
    @State private var clearing: WatchOutbox.Entry?

    var body: some View {
        List {
            if queue.entries.isEmpty {
                Text("No changes waiting").foregroundStyle(.secondary)
            }
            ForEach(queue.entries) { entry in
                Section {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(entry.title).font(.headline).lineLimit(4)
                        if case .reminder(_, let date) = entry.command.action {
                            Label(date.formatted(date: .abbreviated, time: .shortened), systemImage: "bell")
                                .font(.caption)
                        }
                        if case .event(_, let start, let end) = entry.command.action, end > start {
                            Label((start..<end).formatted(date: .abbreviated, time: .shortened), systemImage: "calendar")
                                .font(.caption)
                        }
                        Text(entry.explanation).foregroundStyle(.secondary).font(.footnote)
                    }
                    .padding(.vertical, 4)
                    .privacySensitive()
                    if let text = entry.command.action.captureText, text.count > 42 || text.contains("\n") {
                        NavigationLink("Read Full Text") {
                            ScrollView {
                                Text(verbatim: text)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .privacySensitive()
                                    .padding(.horizontal)
                            }
                            .navigationTitle("Text")
                        }
                        .accessibilityIdentifier("watch.activity.read.\(entry.id.uuidString.lowercased())")
                    }
                    if entry.canReplace {
                        if let title = entry.command.action.captureText,
                           case .reminder = entry.command.action {
                            if !entry.canTryAgain {
                                NavigationLink("New Time") {
                                    WatchReminderRetry(library: library, id: entry.id, title: title)
                                }
                                .accessibilityIdentifier("watch.activity.time.\(entry.id.uuidString.lowercased())")
                            }
                            Button("Save as Task", systemImage: "circle") {
                                library.submit(.task(title), replacing: entry.id)
                            }
                            .accessibilityIdentifier("watch.activity.task.\(entry.id.uuidString.lowercased())")
                        }
                        if entry.canTryAgain {
                            Button("Try Again", systemImage: "arrow.clockwise") {
                                library.submit(entry.command.action, replacing: entry.id)
                            }
                            .accessibilityIdentifier("watch.activity.retry.\(entry.id.uuidString.lowercased())")
                        }
                    }
                    if !entry.pending {
                        Button("Clear") {
                            if entry.result?.succeeded == true || entry.command.action.captureText == nil {
                                library.clear(entry.id)
                            } else {
                                clearing = entry
                            }
                        }
                        .accessibilityIdentifier("watch.activity.clear.\(entry.id.uuidString.lowercased())")
                    }
                }
            }
            if !queue.waiting.isEmpty {
                Button("Sync Now", systemImage: "arrow.triangle.2.circlepath", action: library.refresh)
                    .disabled(library.refreshing || library.connection == .sample)
                    .accessibilityIdentifier("watch.activity.sync")
            }
        }
        .navigationTitle("Changes")
        .confirmationDialog("Clear this unsaved item from your watch?", isPresented: Binding(
            get: { clearing != nil },
            set: { if !$0 { clearing = nil } }
        ), titleVisibility: .visible, presenting: clearing) { entry in
            Button("Clear", role: .destructive) { library.clear(entry.id) }
                .accessibilityIdentifier("watch.activity.confirm")
            Button("Cancel", role: .cancel) {}
                .accessibilityIdentifier("watch.activity.cancel")
        }
    }
}

private extension WatchOutbox.Entry {
    var canTryAgain: Bool {
        if case .reminder(_, let date) = command.action { return date > .now }
        return canReplace
    }

    var explanation: String {
        switch result {
        case nil, .retry:
            if case .reminder = command.action {
                return "Waiting for iPhone. This alert hasn’t been confirmed."
            }
            return "Waiting for iPhone to confirm this change."
        case .expired: return "The reminder time passed before iPhone could schedule it. Nothing was added."
        case .notificationsOff: return "Allow notifications for Lists on iPhone and try again. Nothing was added."
        case .noDestination: return "Choose a default list on iPhone and try again. Nothing was added."
        case .changed: return "This item changed on iPhone. Check the latest version before marking it complete."
        case .checkPhone: return "Check Lists on iPhone before adding this again. The result couldn’t be verified."
        case .invalid: return "iPhone couldn’t read this change. Check it before trying again."
        case .quiet: return "Saved. iPhone delivers Lists notifications quietly."
        case .summarized: return "Saved. Scheduled Summary can delay this alert."
        case .unconfirmed: return "Saved. Check the reminder on iPhone before relying on the alert."
        case .completed: return "Completed."
        case .scheduled: return "Reminder scheduled."
        case .saved: return "Saved on iPhone."
        }
    }
}

private struct WatchReminderRetry: View {
    let library: WatchLibrary
    let id: UUID
    let title: String
    @Environment(\.dismiss) private var dismiss
    @State private var date = WatchCaptureView.suggestedStart()

    var body: some View {
        List {
            Section {
                Text(title).font(.headline).privacySensitive()
                DatePicker("Date", selection: $date, displayedComponents: .date)
                    .accessibilityIdentifier("watch.retry.date")
                DatePicker("Time", selection: $date, displayedComponents: .hourAndMinute)
                    .accessibilityIdentifier("watch.retry.time")
            } footer: {
                if date.timeIntervalSinceNow < 1 {
                    Text("Choose a future time.").foregroundStyle(.red)
                }
                Text("iPhone schedules the alert when it receives your reminder.")
            }
        }
        .navigationTitle("New Time")
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button("Save", systemImage: "checkmark") {
                    guard date.timeIntervalSinceNow >= 1 else {
                        library.problem = "Choose a future time for your reminder."
                        return
                    }
                    if library.submit(.reminder(title, at: date), replacing: id) { dismiss() }
                }
                .disabled(date.timeIntervalSinceNow < 1)
                .accessibilityIdentifier("watch.retry.save")
            }
        }
    }
}
