import SwiftUI

extension QuickCaptureDraft {
    /// Use the same safe defaults as inline entry, then let the user edit
    /// those values in the sheet. A property calendar owns its chosen day.
    /// Choosing this day alone must never create a second schedule.
    static func forView(_ view: DatabaseView, list: ItemList, fields: [DatabaseField],
                        defaultType: Item.ItemType, section: String?, schedule: CalendarCaptureSchedule?,
                        now: Date = .now, calendar: Calendar = .current) -> Self {
        let dateField = fields.first { $0.key == view.calendarDate && $0.kind == .date && view.layout == "calendar" }
        let usesSchedule = schedule != nil && dateField == nil
        var ungrouped = view
        ungrouped.groupBy = nil
        if usesSchedule { ungrouped.newItemType = nil }
        var item = DatabaseInlineEntry.makeItem(title: "", defaultType: defaultType, group: "",
            view: ungrouped, list: list, fields: fields, items: [], now: now)
        if let dateField, let schedule {
            let day = calendar.startOfDay(for: schedule.start)
            _ = DatabaseSchema.set(ISO8601.string(from: day), field: dateField, in: &item)
        }
        var result = newItem(type: item.type, listID: list.id, section: section ?? item.section,
                             schedule: usesSchedule ? schedule : nil, now: now)
        result.flagged = item.flagged
        result.priority = item.priority
        result.viewProperties = fields.compactMap { field in
            guard let value = DatabaseSchema.property(field, in: item) else { return nil }
            return DatabaseInlineEntry.Property(field: field, raw: value.value)
        }
        return result
    }
}

/// Only the properties supplied by a saved view occupy space during capture.
struct QuickCaptureViewDefaults: View {
    @Binding var values: [DatabaseInlineEntry.Property]
    let endEditing: () -> Void
    @State private var expandedDate: UUID?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Section {
            ForEach($values) { $property in
                let field = property.field
                let id = "quickcapture.property." + field.key
                switch field.kind {
                case .date:
                    let date = ISO8601.date(from: property.raw) ?? .now
                    let expanded = expandedDate == field.id
                    Button {
                        endEditing()
                        withAnimation(reduceMotion ? nil : .smooth(duration: 0.2)) {
                            expandedDate = expanded ? nil : field.id
                        }
                    } label: {
                        LabeledContent(field.name) {
                            Text(date, format: .dateTime.day().month().year())
                                .foregroundStyle(expanded ? Color.accentColor : Color.primary)
                                .padding(.horizontal, 10).padding(.vertical, 6)
                                .background(Color(.tertiarySystemFill), in: .rect(cornerRadius: 9))
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(field.name)
                    .accessibilityValue(date.formatted(date: .long, time: .omitted))
                    .accessibilityIdentifier(id)
                    if expanded {
                        DatePicker(field.name, selection: Binding(
                            get: { ISO8601.date(from: property.raw) ?? .now },
                            set: { property.raw = ISO8601.string(from: Calendar.current.startOfDay(for: $0)) }
                        ), displayedComponents: .date)
                        .datePickerStyle(.graphical)
                        .labelsHidden()
                        .accessibilityIdentifier(id + ".picker")
                    }
                case .select:
                    Picker(field.name, selection: $property.raw) {
                        Text("None").tag("")
                        ForEach(field.options) { option in
                            Text(option.name).tag(option.id.uuidString)
                        }
                    }
                    .accessibilityIdentifier(id)
                case .checkbox:
                    Toggle(field.name, isOn: Binding(
                        get: { property.raw == "true" }, set: { property.raw = $0 ? "true" : "false" }
                    ))
                    .accessibilityIdentifier(id)
                default: EmptyView()
                }
            }
        }
    }
}

extension QuickCaptureDraft {
    mutating func changeCaptureDestination(to id: String, parked: inout [String: [DatabaseInlineEntry.Property]],
                                           items: [Item], lists: [ItemList], fileNames: [UUID: String]) {
        guard id != listId else { return }
        parked[listId] = viewProperties
        move(to: id, items: items, lists: lists, fileNames: fileNames)
        viewProperties = parked.removeValue(forKey: id) ?? []
    }

    var invalidCaptureField: DatabaseField? {
        viewProperties.first { !$0.raw.isEmpty && DatabaseSchema.decode($0.raw, field: $0.field) == nil }?.field
    }

    mutating func editCaptureField(_ field: DatabaseField, raw: String, destination: String) {
        guard listId == destination else { return }
        if let index = viewProperties.firstIndex(where: { $0.id == field.id }) {
            viewProperties[index].raw = raw
        } else {
            viewProperties.append(.init(field: field, raw: raw))
        }
    }
}

struct CaptureDestinationProperties: View {
    @Binding var draft: QuickCaptureDraft
    let fields: [DatabaseField]
    let source: Item?
    let endEditing: () -> Void
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var expanded = false

    private func value(_ field: DatabaseField) -> String {
        draft.viewProperties.first { $0.id == field.id }?.raw
            ?? source.flatMap { DatabaseSchema.property(field, in: $0)?.value } ?? ""
    }

    var body: some View {
        let destination = draft.listId
        let visible = expanded ? fields : fields.enumerated().compactMap { index, field in
            index < 5 || !value(field).isEmpty ? field : nil
        }
        Section {
            ForEach(visible) { field in
                let raw = value(field)
                let identifier = "quickcapture.property." + field.key
                let stacked = typeSize.isAccessibilitySize
                let layout = stacked ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4))
                    : AnyLayout(HStackLayout(spacing: 12))
                layout {
                    HStack(spacing: 8) {
                        Image(systemName: field.kind?.symbol ?? "questionmark.square")
                            .frame(width: 20).accessibilityHidden(true)
                        Text(field.name)
                    }
                    .font(.subheadline).foregroundStyle(.secondary)
                    .frame(width: stacked ? nil : 142, alignment: .leading)
                    if field.kind == .text || field.kind == .number || field.kind == .url {
                        TextField("Empty", text: Binding(get: { value(field) }, set: {
                            draft.editCaptureField(field, raw: $0, destination: destination)
                        }))
                        .keyboardType(field.kind == .number ? .numbersAndPunctuation : field.kind == .url ? .URL : .default)
                        .textInputAutocapitalization(field.kind == .url ? .never : .sentences)
                        .autocorrectionDisabled(field.kind != .text)
                        .font(.subheadline)
                        .accessibilityLabel(field.name)
                        .accessibilityIdentifier(identifier)
                    } else {
                        DatabasePropertyValue(field: field, value: raw, identifier: identifier, onSave: { newValue in
                            draft.editCaptureField(field, raw: newValue, destination: destination)
                        }, onBeginEditing: endEditing)
                    }
                }
                .listRowInsets(EdgeInsets(top: 2, leading: 16, bottom: 2, trailing: 16))
            }
            if visible.count < fields.count {
                Button("Show All Properties") { expanded = true }
                    .accessibilityIdentifier("quickcapture.properties.expand")
            }
        }
    }
}
