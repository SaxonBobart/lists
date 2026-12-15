import SwiftUI

struct EventDateRows: View {
    let idPrefix: String
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @Binding var due: Date
    @Binding var endDate: Date
    @Binding var allDay: Bool

    var body: some View {
        DatePicker(
            selection: $due,
            displayedComponents: allDay ? [.date] : [.date, .hourAndMinute]
        ) {
            Text("Starts")
        }
        .tint(ListsTokens.accent)
        .accessibilityLabel("Starts")
        .accessibilityIdentifier("\(idPrefix).due")

        DatePicker(
            selection: $endDate,
            in: (allDay ? Calendar.current.startOfDay(for: due) : due.addingTimeInterval(60))...,
            displayedComponents: allDay ? [.date] : [.date, .hourAndMinute]
        ) {
            Text("Ends")
        }
        .tint(ListsTokens.accent)
        .accessibilityLabel("Ends")
        .accessibilityIdentifier("\(idPrefix).ends")

        Toggle(isOn: allDayBinding) {
            DetailFormRowLabel(title: "All Day", subtitle: nil, systemImage: "calendar")
        }
        .tint(.green)
        .accessibilityIdentifier("\(idPrefix).allday")
    }

    private var allDayBinding: Binding<Bool> {
        Binding(
            get: { allDay },
            set: { newValue in
                withAnimation(reduceMotion ? nil : .smooth) {
                    allDay = newValue
                }
            }
        )
    }
}
