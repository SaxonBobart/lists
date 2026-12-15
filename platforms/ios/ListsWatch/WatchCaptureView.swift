import SwiftUI

struct WatchCaptureView: View {
    let library: WatchLibrary
    @Environment(\.dismiss) private var dismiss
    @State private var kind: Kind = .task
    @State private var text = ""
    @State private var start = WatchCaptureView.suggestedStart()
    @State private var duration = 60
    @State private var discarding = false

    private enum Kind: String, CaseIterable {
        case task = "Task"
        case reminder = "Reminder"
        case note = "Note"
        case event = "Event"

        var symbol: String {
            switch self {
            case .task: "circle"
            case .reminder: "bell"
            case .note: "note.text"
            case .event: "calendar"
            }
        }
    }

    static func suggestedStart() -> Date {
        let date = Date.now.addingTimeInterval(3_600)
        return Calendar.current.dateInterval(of: .minute, for: date)?.start ?? date
    }

    private var action: WatchCommand.Action {
        switch kind {
        case .task: .task(text)
        case .reminder: .reminder(text, at: start)
        case .note: .note(text)
        case .event: .event(text, start: start, end: start.addingTimeInterval(TimeInterval(duration * 60)))
        }
    }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    TextField(kind == .note ? "Write a note" : "Title", text: $text)
                        .privacySensitive()
                        .accessibilityIdentifier("watch.capture.text")
                    Picker("Type", selection: $kind) {
                        ForEach(Kind.allCases, id: \.self) { option in
                            Label(option.rawValue, systemImage: option.symbol).tag(option)
                                .accessibilityIdentifier("watch.capture.type.\(option.rawValue.lowercased())")
                        }
                    }
                    .pickerStyle(.navigationLink)
                    .accessibilityIdentifier("watch.capture.type")
                    if kind == .reminder || kind == .event {
                        DatePicker("Date", selection: $start, displayedComponents: .date)
                            .accessibilityIdentifier("watch.capture.date")
                        DatePicker("Time", selection: $start, displayedComponents: .hourAndMinute)
                            .accessibilityIdentifier("watch.capture.time")
                    }
                    if kind == .event {
                        Picker("Duration", selection: $duration) {
                            ForEach([15, 30, 45, 60, 90, 120], id: \.self) { minutes in
                                Text(Duration.seconds(minutes * 60).formatted(.units(allowed: [.hours, .minutes], width: .abbreviated)))
                                    .tag(minutes)
                                    .accessibilityIdentifier("watch.capture.duration.\(minutes)")
                            }
                        }
                        .pickerStyle(.navigationLink)
                        .accessibilityIdentifier("watch.capture.duration")
                    }
                } footer: {
                    VStack(alignment: .leading, spacing: 2) {
                        if text.utf8.count > WatchCommand.textLimit {
                            Text("Shorten the text to send it.").foregroundStyle(.red)
                        }
                        if kind == .reminder {
                            if start.timeIntervalSinceNow < 1 {
                                Text("Choose a future time.").foregroundStyle(.red)
                            }
                            Text("iPhone schedules the alert after it receives your reminder.")
                        } else if library.connection != .reachable {
                            Text("Saved here until iPhone connects.")
                        }
                        if let destination = library.outbox?.agenda?.defaultList {
                            Text("Default list · \(destination)").privacySensitive()
                        }
                    }
                }
            }
            .navigationTitle(kind.rawValue)
            .interactiveDismissDisabled(!text.isEmpty)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel", systemImage: "xmark") {
                        if text.isEmpty { dismiss() }
                        else { discarding = true }
                    }
                    .accessibilityIdentifier("watch.capture.cancel")
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Add", systemImage: "checkmark") {
                        if kind == .reminder && start.timeIntervalSinceNow < 1 {
                            library.problem = "Choose a future time for your reminder."
                            return
                        }
                        if library.submit(action) { dismiss() }
                    }
                    .disabled(!action.isValid || kind == .reminder && start.timeIntervalSinceNow < 1)
                    .accessibilityIdentifier("watch.capture.add")
                }
            }
            .confirmationDialog("Discard this item?", isPresented: $discarding, titleVisibility: .visible) {
                Button("Discard", role: .destructive) { dismiss() }
                    .accessibilityIdentifier("watch.capture.discard")
                Button("Keep Editing", role: .cancel) {}
                    .accessibilityIdentifier("watch.capture.keep")
            }
        }
    }
}
