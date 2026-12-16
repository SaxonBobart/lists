import SwiftUI

/// Retain invalid/failed input and serialize rapid live changes in user order.
@MainActor @Observable final class DatabaseValueDraft {
    var raw: String
    var error: String? {
        didSet { if (oldValue == nil) != (error == nil) { onErrorVisibilityChanged() } }
    }
    @ObservationIgnored var onErrorVisibilityChanged: () -> Void = {}
    private(set) var pendingSaves = 0
    // A number or URL can be unfinished without showing an error while typing.
    @ObservationIgnored private var incomplete = false
    var readyForExport: Bool { !incomplete && pendingSaves == 0 && error == nil }
    @ObservationIgnored private var lastSave: Task<Void, Never>?
    @ObservationIgnored private var generation = 0
    init(raw: String) { self.raw = raw }

    func edit(_ value: String, field: DatabaseField, using onEdit: @MainActor (String) -> Bool) {
        raw = value
        generation &+= 1
        // Intermediate number/URL input stays local until it is valid.
        incomplete = !value.isEmpty && DatabaseSchema.decode(value, field: field) == nil
        guard !incomplete else { error = nil; return }
        error = onEdit(value) ? nil : DatabaseValueError.itemUnavailable.localizedDescription
    }

    @discardableResult
    func validate(field: DatabaseField) -> Bool {
        guard raw.isEmpty || DatabaseSchema.decode(raw, field: field) != nil else {
            error = "Enter a valid \(field.kind?.label.lowercased() ?? "property") value."
            return false
        }
        return true
    }

    func save(_ value: String, field: DatabaseField,
              using onSave: @escaping @MainActor (String) async throws -> Void,
              onSuccess: @escaping @MainActor () -> Void = {}) {
        raw = value
        generation &+= 1
        incomplete = false
        let version = generation
        guard value.isEmpty || DatabaseSchema.decode(value, field: field) != nil else {
            error = "Enter a valid \(field.kind?.label.lowercased() ?? "property") value."
            return
        }
        error = nil
        pendingSaves += 1
        let previous = lastSave
        lastSave = Task {
            await previous?.value
            defer { pendingSaves -= 1 }
            do {
                try await onSave(value)
                if generation == version { error = nil; onSuccess() }
            } catch {
                if generation == version { self.error = error.localizedDescription }
            }
        }
    }

    func finishSaving() async { await lastSave?.value }
    func receive(_ value: String, editing: Bool) {
        if !editing && readyForExport { raw = value }
    }
}

/// Keep editing state and invalid drafts when native cells leave the viewport.
@MainActor @Observable final class DatabaseValueDraftCache {
    @ObservationIgnored private var values: [String: DatabaseValueDraft] = [:]
    private(set) var sizingRevision = 0
    func existingDraft(for key: String) -> DatabaseValueDraft? { values[key] }
    func draft(for key: String, value: String) -> DatabaseValueDraft {
        if let value = values[key] { return value }
        let draft = DatabaseValueDraft(raw: value)
        draft.onErrorVisibilityChanged = { [weak self] in self?.sizingRevision &+= 1 }
        values[key] = draft
        return draft
    }
}

/// The editor always receives the exact decimal string. Only group digits
/// when a whole number can be shown without losing precision or spelling.
enum DatabaseNumberText {
    static func grouped(_ raw: String, locale: Locale = .current) -> String? {
        guard let number = Int64(raw), number.magnitude >= 1000, String(number) == raw else { return nil }
        return number.formatted(.number.locale(locale))
    }
}

extension DatabaseField {
    /// The app's read-only surfaces share the same localised display.
    /// Editors, filtering, exports and links continue to use raw values.
    func displayValue(_ raw: String, locale: Locale = .current) -> String {
        if kind == .number, let number = DatabaseNumberText.grouped(raw, locale: locale) { return number }
        return DatabaseSchema.display(raw, field: self)
    }
}

/// In a phone form the field name and its editable value share a row.
/// At large text sizes give both the full width.
struct PropertyFormRow<Content: View>: View {
    let field: DatabaseField
    @ViewBuilder let content: Content
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        let stacked = typeSize.isAccessibilitySize
        let layout = stacked ? AnyLayout(VStackLayout(alignment: .leading, spacing: 2))
            : AnyLayout(HStackLayout(spacing: 12))
        layout {
            HStack(spacing: 12) {
                Image(systemName: field.kind?.symbol ?? "questionmark.square")
                    .imageScale(.small).foregroundStyle(.secondary)
                    .frame(width: 24).accessibilityHidden(true)
                Text(field.name).fixedSize(horizontal: false, vertical: true)
            }
            .layoutPriority(1)
            content.frame(maxWidth: .infinity, alignment: stacked ? .leading : .trailing)
                .frame(minWidth: stacked ? nil : 84)
        }
        .font(.body)
        .frame(minHeight: 44)
        .padding(.vertical, stacked ? 6 : 0)
    }
}

/// Shared by document rows and table cells. Simple values edit in place.
struct DatabasePropertyValue: View {
    let field: DatabaseField
    let value: String
    let identifier: String
    let inForm: Bool
    @Environment(\.dynamicTypeSize) private var typeSize
    private var trailing: Bool { inForm && !typeSize.isAccessibilitySize }
    let onSave: @MainActor (String) async throws -> Void
    var onEdit: (@MainActor (String) -> Bool)?
    var onSaveDefinition: (@MainActor (DatabaseField) async throws -> Void)?
    var onBeginEditing: () -> Void = {}
    var onEndEditing: () -> Void = {}
    @State private var draft: DatabaseValueDraft
    @State private var showingPicker = false
    @FocusState private var focused: Bool
    @Environment(\.locale) private var locale

    init(field: DatabaseField, value: String, identifier: String, draft: DatabaseValueDraft? = nil, inForm: Bool = false,
         onSave: @escaping @MainActor (String) async throws -> Void,
         onEdit: (@MainActor (String) -> Bool)? = nil,
         onSaveDefinition: (@MainActor (DatabaseField) async throws -> Void)? = nil,
         onBeginEditing: @escaping () -> Void = {}, onEndEditing: @escaping () -> Void = {}) {
        self.inForm = inForm
        self.field = field; self.value = value; self.identifier = identifier
        self.onSave = onSave; self.onEdit = onEdit; self.onSaveDefinition = onSaveDefinition; self.onBeginEditing = onBeginEditing
        self.onEndEditing = onEndEditing
        _draft = State(initialValue: draft ?? DatabaseValueDraft(raw: value))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            valueControl.frame(maxWidth: inForm ? .infinity : nil, alignment: trailing ? .trailing : .leading)
            if let error = draft.error {
                Text(error).font(.caption).foregroundStyle(.red).lineLimit(3)
                Button("Retry") {
                    if let onEdit { draft.edit(draft.raw, field: field, using: onEdit); draft.validate(field: field) }
                    else { draft.save(draft.raw, field: field, using: onSave) }
                }
                    .accessibilityIdentifier(identifier + ".retry")
            }
        }
        .onChange(of: value) { _, value in draft.receive(value, editing: focused) }
        .onChange(of: focused) { _, focused in
            if focused { onBeginEditing(); return }
            onEndEditing()
            if onEdit != nil { draft.validate(field: field) }
            else if draft.raw != value { draft.save(draft.raw, field: field, using: onSave) }
        }
        .onDisappear {
            if focused {
                focused = false
                onEndEditing()
            }
        }
        .contextMenu {
            if field.kind != nil {
                Button("Clear Value", systemImage: "minus.circle", role: .destructive) {
                    draft.save("", field: field, using: onSave)
                }.accessibilityIdentifier(identifier + ".clear")
            }
        }
    }

    @ViewBuilder private var valueControl: some View {
        if field.kind == .checkbox {
            Button {
                onBeginEditing()
                draft.save(draft.raw == "true" ? "false" : "true", field: field, using: onSave)
            } label: {
                Image(systemName: draft.raw == "true" ? "checkmark.square.fill" : "square")
                    .font(.body).frame(minWidth: 44, minHeight: 44, alignment: trailing ? .trailing : .leading)
            }
            .buttonStyle(.plain).foregroundStyle(draft.raw == "true" ? Color.primary : Color.secondary)
            .accessibilityLabel(field.name).accessibilityValue(draft.raw == "true" ? "Checked" : "Unchecked")
            .accessibilityIdentifier(identifier)
        } else if field.kind == .text || field.kind == .number || field.kind == .url {
            let display = field.kind == .number && !focused && draft.error == nil
                ? DatabaseNumberText.grouped(draft.raw, locale: locale) : nil
            TextField(inForm ? "—" : "Empty", text: Binding(get: { draft.raw }, set: {
                if let onEdit { draft.edit($0, field: field, using: onEdit) }
                else { draft.raw = $0 }
            }), axis: field.kind == .text ? .vertical : .horizontal)
                .focused($focused).textFieldStyle(.plain).font(inForm ? .body : .subheadline)
                .multilineTextAlignment(trailing ? .trailing : .leading)
                .keyboardType(field.kind == .number ? .numbersAndPunctuation : field.kind == .url ? .URL : .default)
                .textInputAutocapitalization(field.kind == .url ? .never : .sentences)
                .autocorrectionDisabled(field.kind != .text)
                .submitLabel(field.kind == .text ? .return : .done).lineLimit(1...2).frame(minHeight: 44)
                .foregroundStyle(display != nil ? Color.clear : inForm && !focused ? Color.secondary : Color.primary)
                .overlay(alignment: trailing ? .trailing : .leading) {
                    if let display {
                        Text(display).font(inForm ? .body.monospacedDigit() : .subheadline.monospacedDigit())
                            .foregroundStyle(inForm ? Color.secondary : Color.primary)
                            .lineLimit(1).minimumScaleFactor(0.8)
                            .accessibilityHidden(true).allowsHitTesting(false)
                    }
                }
                .onSubmit { focused = false }
                .accessibilityLabel(field.name).accessibilityIdentifier(identifier)
        } else if field.kind != nil {
            Button {
                onBeginEditing(); showingPicker = true
            } label: {
                if inForm {
                    HStack(spacing: 6) {
                        if draft.raw.isEmpty {
                            Text("None").foregroundStyle(.secondary)
                        } else if field.kind == .date {
                            Text(field.displayValue(draft.raw)).foregroundStyle(.secondary)
                        } else {
                            DatabaseValueLabel(field: field, raw: draft.raw)
                        }
                        Image(systemName: field.kind == .date ? "chevron.right" : "chevron.up.chevron.down")
                            .font(.caption.weight(.semibold)).foregroundStyle(.tertiary)
                    }
                    .frame(maxWidth: .infinity, minHeight: 44, alignment: trailing ? .trailing : .leading)
                    .contentShape(Rectangle())
                } else {
                    DatabaseValueLabel(field: field, raw: draft.raw, compact: true)
                        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading).contentShape(Rectangle())
                }
            }
            .buttonStyle(.plain).accessibilityLabel(field.name)
            .accessibilityValue(field.displayValue(draft.raw))
            .accessibilityIdentifier(identifier)
            .popover(isPresented: $showingPicker) {
                DatabaseValueEditor(field: field, raw: draft.raw, draft: draft, onSave: onSave, onSaveDefinition: onSaveDefinition)
                    .presentationCompactAdaptation(.sheet)
            }
        } else {
            Text(value.isEmpty ? "Empty" : value).font(.subheadline).foregroundStyle(.secondary)
        }
    }
}

enum OptionColor: String, CaseIterable {
    case gray, orange, green, purple, blue, pink, teal, red, yellow, indigo

    var tint: Color {
        switch self {
        case .gray: .gray
        case .orange: .orange
        case .green: .green
        case .purple: .purple
        case .blue: .blue
        case .pink: .pink
        case .teal: .teal
        case .red: .red
        case .yellow: .yellow
        case .indigo: .indigo
        }
    }

    // A stronger shade of the fill keeps small labels readable in both appearances.
    func ink(_ scheme: ColorScheme) -> Color {
        let shades: (Int, Int) = switch self {
        case .gray: (0x48484A, 0xD1D1D6)
        case .orange: (0x8B4000, 0xFFBB72)
        case .green: (0x146431, 0x79E69A)
        case .purple: (0x77258F, 0xE5A5FF)
        case .blue: (0x004EAA, 0x92C8FF)
        case .pink: (0xA70F48, 0xFF9CB9)
        case .teal: (0x00616B, 0x87E4EB)
        case .red: (0xAC221F, 0xFF9993)
        case .yellow: (0x755400, 0xFFE278)
        case .indigo: (0x4333A0, 0xBFB6FF)
        }
        let rgb = scheme == .dark ? shades.1 : shades.0
        return Color(red: Double(rgb >> 16) / 255, green: Double((rgb >> 8) & 255) / 255, blue: Double(rgb & 255) / 255)
    }

    // Native menu rows template SF Symbols, dropping their individual tints.
    @MainActor var menuSwatch: Image {
        let size = CGSize(width: 16, height: 16)
        let image = UIGraphicsImageRenderer(size: size).image { context in
            context.cgContext.setFillColor(UIColor(tint).cgColor)
            context.cgContext.fillEllipse(in: CGRect(origin: .zero, size: size))
        }
        return Image(uiImage: image.withRenderingMode(.alwaysOriginal)).renderingMode(.original)
    }

    static func resolve(_ option: DatabaseOption, in field: DatabaseField) -> Self {
        if let color = option.color { return Self(rawValue: color) ?? .gray }
        let index = field.options.firstIndex { $0.id == option.id } ?? 0
        return allCases[index % allCases.count]
    }
}

private struct OptionColorMenu: View {
    let option: DatabaseOption
    let field: DatabaseField
    let change: @MainActor (String?) -> Void

    var body: some View {
        let selected = OptionColor.resolve(option, in: field)
        let id = "database.option.color." + option.id.uuidString.lowercased()
        Menu {
            Picker("Color", selection: Binding(get: { option.color }, set: { change($0) })) {
                Text("Automatic").tag(String?.none).accessibilityIdentifier(id + ".automatic")
                ForEach(OptionColor.allCases, id: \.self) { color in
                    Label {
                        Text(color.rawValue.capitalized)
                    } icon: {
                        color.menuSwatch
                    }
                    .tag(Optional(color.rawValue))
                    .accessibilityIdentifier(id + "." + color.rawValue)
                }
            }.pickerStyle(.inline)
        } label: {
            HStack(spacing: 4) {
                Circle().fill(selected.tint).frame(width: 15, height: 15)
                Image(systemName: "chevron.up.chevron.down").font(.caption2).foregroundStyle(.secondary)
            }.frame(width: 44, height: 44).contentShape(Rectangle())
        }
        .buttonStyle(.borderless)
        .accessibilityLabel("Color for \(option.name)")
        .accessibilityValue(selected.rawValue.capitalized)
        .accessibilityIdentifier(id)
    }
}

struct DatabaseOptionBadge: View {
    let field: DatabaseField
    let id: UUID
    @Environment(\.colorScheme) private var scheme
    var removable = false

    var body: some View {
        let option = field.options.first { $0.id == id }
        let color = option.map { OptionColor.resolve($0, in: field) } ?? .gray
        HStack(spacing: 5) {
            Text(option?.name ?? "Unavailable option").lineLimit(2)
            if removable { Image(systemName: "xmark").font(.caption2.weight(.semibold)) }
        }
        .font(.subheadline.weight(.medium))
        .foregroundStyle(color.ink(scheme))
        .padding(.horizontal, 8).padding(.vertical, 3)
        .background(color.tint.opacity(0.16), in: RoundedRectangle(cornerRadius: 7, style: .continuous))
    }
}

struct DatabaseValueLabel: View {
    let field: DatabaseField
    let raw: String
    var compact = false
    var body: some View {
        switch DatabaseSchema.decode(raw, field: field) {
        case .select(let id):
            DatabaseOptionBadge(field: field, id: id)
        case .multiSelect(let ids) where compact && !ids.isEmpty:
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 4) {
                    ForEach(ids, id: \.self) { id in DatabaseOptionBadge(field: field, id: id) }
                }.fixedSize()
                HStack(spacing: 4) {
                    if let first = ids.first { DatabaseOptionBadge(field: field, id: first) }
                    if ids.count > 1 {
                        Text("+\(ids.count - 1)").font(.caption).foregroundStyle(.secondary).fixedSize()
                    }
                }
            }
        case .multiSelect(let ids) where !ids.isEmpty:
            WrapLayout(horizontalSpacing: 4, verticalSpacing: 4, constrainItems: true) {
                ForEach(ids, id: \.self) { id in DatabaseOptionBadge(field: field, id: id) }
            }
        case .checkbox(let checked):
            Image(systemName: checked ? "checkmark.square.fill" : "square")
                .foregroundStyle(checked ? Color.primary : Color.secondary)
                .accessibilityLabel(checked ? "Checked" : "Unchecked")
        default:
            if raw.isEmpty && field.kind == .checkbox {
                Image(systemName: "square").foregroundStyle(.secondary).accessibilityLabel("Unchecked")
            } else if raw.isEmpty || raw == "[]" && field.kind == .multiSelect {
                Text("Empty").foregroundStyle(.tertiary)
            } else if field.kind == .select || field.kind == .multiSelect {
                Text("Unavailable option").foregroundStyle(.secondary)
            } else {
                Text(field.displayValue(raw)).font(.subheadline).foregroundStyle(.secondary)
            }
        }
    }
}

/// One contextual picker, with live changes and errors kept beside the value.
struct DatabaseValueEditor: View {
    @State private var field: DatabaseField
    @State private var draft: DatabaseValueDraft
    @State private var newOption = ""
    @State private var addingOption = false
    @State private var optionError: String?
    @State private var colorError: String?
    let onSave: @MainActor (String) async throws -> Void
    var onSaveDefinition: (@MainActor (DatabaseField) async throws -> Void)?
    @Environment(\.dismiss) private var dismiss
    init(field: DatabaseField, raw: String, draft: DatabaseValueDraft? = nil,
         onSave: @escaping @MainActor (String) async throws -> Void,
         onSaveDefinition: (@MainActor (DatabaseField) async throws -> Void)? = nil) {
        _field = State(initialValue: field); _draft = State(initialValue: draft ?? DatabaseValueDraft(raw: raw))
        self.onSave = onSave; self.onSaveDefinition = onSaveDefinition
    }
    private var selectedIDs: [UUID] {
        if field.kind == .select { return UUID(uuidString: draft.raw).map { [$0] } ?? [] }
        return (try? JSONDecoder().decode([UUID].self, from: Data(draft.raw.utf8))) ?? []
    }
    var body: some View {
        NavigationStack {
            Form {
                if field.kind == .select || field.kind == .multiSelect {
                    if !selectedIDs.isEmpty {
                        Section {
                            WrapLayout(horizontalSpacing: 6, verticalSpacing: 6, constrainItems: true) {
                                ForEach(selectedIDs, id: \.self) { id in
                                    Button { toggle(id) } label: {
                                        DatabaseOptionBadge(field: field, id: id, removable: true)
                                            .frame(minHeight: 44)
                                    }.buttonStyle(.plain)
                                        .accessibilityLabel("Remove " + (field.options.first { $0.id == id }?.name ?? "option"))
                                        .accessibilityIdentifier("database.value.selected." + id.uuidString.lowercased())
                                }
                            }
                        }
                    }
                    Section("Options") {
                        ForEach(field.options) { option in
                            HStack {
                                Button { toggle(option.id) } label: {
                                    HStack {
                                        DatabaseOptionBadge(field: field, id: option.id)
                                        Spacer()
                                        if selectedIDs.contains(option.id) { Image(systemName: "checkmark") }
                                    }.frame(minHeight: 44).contentShape(Rectangle())
                                }.buttonStyle(.plain)
                                    .accessibilityIdentifier("database.value.option." + option.id.uuidString.lowercased())
                                if onSaveDefinition != nil {
                                    OptionColorMenu(option: option, field: field) { setColor($0, for: option.id) }
                                }
                            }
                        }
                        if onSaveDefinition != nil {
                            HStack {
                                TextField("New option", text: $newOption).accessibilityIdentifier("database.value.option.name")
                                Button("Add", systemImage: "plus", action: addOption)
                                    .labelStyle(.iconOnly).disabled(newOption.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || addingOption)
                                    .accessibilityIdentifier("database.value.option.add")
                            }
                        }
                    }
                } else if field.kind == .date {
                    if draft.raw.isEmpty {
                        Button("Use Today") { draft.save(ISO8601.string(from: .now), field: field, using: onSave) }
                            .accessibilityIdentifier("database.value.date.today")
                    }
                    DatePicker("Date", selection: Binding(get: { ISO8601.date(from: draft.raw) ?? .now }, set: {
                        draft.save(ISO8601.string(from: $0), field: field, using: onSave)
                    }), displayedComponents: .date)
                    .datePickerStyle(.graphical).accessibilityIdentifier("database.value.date")
                }
                if let colorError { Text(colorError).foregroundStyle(.red) }
                if let optionError {
                    Section {
                        Text(optionError).foregroundStyle(.red)
                        Button("Retry Adding Option", action: addOption).accessibilityIdentifier("database.value.option.retry")
                    }
                }
                if let error = draft.error {
                    Section {
                        Text(error).foregroundStyle(.red)
                        Button("Retry") { draft.save(draft.raw, field: field, using: onSave) }
                            .accessibilityIdentifier("database.value.retry")
                    }
                }
                Button("Clear Value", role: .destructive) {
                    draft.save("", field: field, using: onSave, onSuccess: { dismiss() })
                }.accessibilityIdentifier("database.value.clear")
            }
            .disabled(addingOption)
            .navigationTitle(field.name).navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) {
                Button("Done", systemImage: "checkmark") { dismiss() }.labelStyle(.iconOnly)
                    .disabled(draft.pendingSaves > 0 || addingOption).accessibilityIdentifier("database.value.done")
            } }
        }
        .tint(ListsTokens.neutralControlTint).presentationDetents([.medium, .large]).presentationDragIndicator(.visible)
        .interactiveDismissDisabled(draft.pendingSaves > 0 || addingOption)
    }
    private func toggle(_ id: UUID) {
        if field.kind == .select {
            let raw = selectedIDs.contains(id) ? "" : id.uuidString
            draft.save(raw, field: field, using: onSave, onSuccess: { dismiss() })
        } else {
            var ids = selectedIDs.filter { $0 != id }
            if !selectedIDs.contains(id) { ids.append(id) }
            guard let bytes = try? JSONEncoder().encode(ids), let raw = String(data: bytes, encoding: .utf8) else { return }
            draft.save(raw, field: field, using: onSave)
        }
    }
    private func setColor(_ color: String?, for id: UUID) {
        guard let onSaveDefinition, let index = field.options.firstIndex(where: { $0.id == id }) else { return }
        var updated = field
        updated.options[index].color = color
        addingOption = true
        colorError = nil
        Task {
            defer { addingOption = false }
            do {
                try await onSaveDefinition(updated)
                field = updated
            } catch { colorError = error.localizedDescription }
        }
    }

    private func addOption() {
        guard let onSaveDefinition else { return }
        let name = newOption.trimmingCharacters(in: .whitespacesAndNewlines)
        if let existing = field.options.first(where: { DatabaseSchema.normalized($0.name) == DatabaseSchema.normalized(name) }) {
            newOption = ""; toggle(existing.id); return
        }
        addingOption = true
        optionError = nil
        let option = DatabaseOption(name: name)
        var updated = field; updated.options.append(option)
        Task {
            defer { addingOption = false }
            do { try await onSaveDefinition(updated); field = updated; newOption = ""; toggle(option.id) }
            catch { optionError = error.localizedDescription }
        }
    }
}

/// Name, type, options and an optional first value all live in one creation sheet.
struct DatabaseFieldEditor: View {
    let existingFields: [DatabaseField]
    let isExisting: Bool
    let includesInitialValue: Bool
    let onSave: @MainActor (DatabaseField, String) async throws -> Void
    @State private var field: DatabaseField
    @State private var raw = ""
    @State private var error: String?
    @State private var saving = false
    @Environment(\.dismiss) private var dismiss
    init(field: DatabaseField = .init(name: ""), existingFields: [DatabaseField],
         onSave: @escaping @MainActor (DatabaseField) async throws -> Void) {
        _field = State(initialValue: field); self.existingFields = existingFields
        isExisting = existingFields.contains { $0.id == field.id }; includesInitialValue = false
        self.onSave = { field, _ in try await onSave(field) }
    }
    init(existingFields: [DatabaseField], onCreate: @escaping @MainActor (DatabaseField, String) async throws -> Void) {
        _field = State(initialValue: DatabaseField(name: "")); self.existingFields = existingFields
        isExisting = false; includesInitialValue = true; onSave = onCreate
    }
    private var valid: Bool {
        let hasOptions = field.kind == .select || field.kind == .multiSelect
        return !DatabaseSchema.normalized(field.name).isEmpty
            && !existingFields.contains { $0.id != field.id && DatabaseSchema.normalized($0.name) == DatabaseSchema.normalized(field.name) }
            && (!hasOptions || (!field.options.contains { $0.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
                && Set(field.options.map { DatabaseSchema.normalized($0.name) }).count == field.options.count))
            && (raw.isEmpty || DatabaseSchema.decode(raw, field: field) != nil)
    }
    var body: some View {
        NavigationStack {
            Form {
                Section {
                    HStack {
                        Image(systemName: field.kind?.symbol ?? "questionmark.square")
                            .foregroundStyle(.secondary)
                            .frame(width: 38, height: 38)
                            .background(.quaternary, in: RoundedRectangle(cornerRadius: 10))
                        TextField("Property name", text: $field.name)
                            .font(.headline)
                            .accessibilityIdentifier("database.field.name")
                    }
                    if isExisting {
                        LabeledContent("Type", value: field.kind?.label ?? field.type)
                    } else {
                        Picker("Type", selection: $field.type) {
                            ForEach(DatabaseField.Kind.allCases) { Label($0.label, systemImage: $0.symbol).tag($0.rawValue) }
                        }.pickerStyle(.menu).accessibilityIdentifier("database.field.type")
                    }
                }
                if field.kind == .select || field.kind == .multiSelect {
                    Section("Options") {
                        ForEach($field.options) { $option in
                            HStack {
                                OptionColorMenu(option: option, field: field) { option.color = $0 }
                                TextField("Option", text: $option.name).accessibilityIdentifier("database.field.option." + option.id.uuidString.lowercased())
                                Button("Remove option", systemImage: "minus.circle", role: .destructive) { removeOption(option.id) }
                                    .buttonStyle(.borderless).labelStyle(.iconOnly).accessibilityIdentifier("database.field.option.remove." + option.id.uuidString.lowercased())
                            }
                        }
                        Button("Add Option", systemImage: "plus") { field.options.append(.init(name: "")) }
                            .accessibilityIdentifier("database.field.option.add")
                    }
                }
                if includesInitialValue { Section("Initial value") { initialValueControl } }
                if let error { Text(error).foregroundStyle(.red) }
            }
            .navigationTitle(isExisting ? "Edit Property" : "New Property").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel", systemImage: "xmark") { dismiss() }.labelStyle(.iconOnly).accessibilityIdentifier("database.field.cancel")
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(isExisting ? "Save" : "Create", systemImage: "checkmark", action: save)
                        .labelStyle(.iconOnly).disabled(!valid || saving).accessibilityIdentifier("database.field.save")
                }
            }.disabled(saving).interactiveDismissDisabled(saving)
        }
        .tint(ListsTokens.neutralControlTint).presentationDetents([.medium, .large]).presentationDragIndicator(.visible)
    }
    @ViewBuilder private var initialValueControl: some View {
        if field.kind == .checkbox {
            Toggle("Checked", isOn: Binding(get: { raw == "true" }, set: { raw = $0 ? "true" : "false" }))
                .accessibilityIdentifier("database.field.initial.checkbox")
        } else if field.kind == .date {
            Toggle("Include date", isOn: Binding(get: { !raw.isEmpty }, set: { raw = $0 ? ISO8601.string(from: .now) : "" }))
                .accessibilityIdentifier("database.field.initial.hasdate")
            if !raw.isEmpty {
                DatePicker("Date", selection: Binding(get: { ISO8601.date(from: raw) ?? .now }, set: { raw = ISO8601.string(from: $0) }), displayedComponents: .date)
                    .accessibilityIdentifier("database.field.initial.date")
            }
        } else if field.kind == .select || field.kind == .multiSelect {
            ForEach(field.options) { option in
                Button {
                    if field.kind == .select { raw = raw == option.id.uuidString ? "" : option.id.uuidString }
                    else {
                        var selected = (try? JSONDecoder().decode([UUID].self, from: Data(raw.utf8))) ?? []
                        if selected.contains(option.id) { selected.removeAll { $0 == option.id } } else { selected.append(option.id) }
                        raw = String(decoding: (try? JSONEncoder().encode(selected)) ?? Data(), as: UTF8.self)
                    }
                } label: {
                    HStack { DatabaseOptionBadge(field: field, id: option.id); Spacer(); if raw.contains(option.id.uuidString) { Image(systemName: "checkmark") } }
                }.accessibilityIdentifier("database.field.initial.option." + option.id.uuidString.lowercased())
            }
        } else {
            TextField("Empty", text: $raw).keyboardType(field.kind == .number ? .numbersAndPunctuation : field.kind == .url ? .URL : .default)
                .textInputAutocapitalization(field.kind == .url ? .never : .sentences)
                .accessibilityIdentifier("database.field.initial.text")
        }
    }
    private func removeOption(_ id: UUID) {
        field.options.removeAll { $0.id == id }
        if field.kind == .select && UUID(uuidString: raw) == id { raw = "" }
        if field.kind == .multiSelect, let selected = try? JSONDecoder().decode([UUID].self, from: Data(raw.utf8)) {
            raw = String(decoding: (try? JSONEncoder().encode(selected.filter { $0 != id })) ?? Data(), as: UTF8.self)
        }
    }
    private func save() {
        field.name = field.name.trimmingCharacters(in: .whitespacesAndNewlines)
        saving = true
        Task {
            defer { saving = false }
            do { try await onSave(field, raw); dismiss() } catch { self.error = error.localizedDescription }
        }
    }
}

struct DocumentDatabasePropertiesView: View {
    let store: ItemStore
    let itemID: UUID
    private var item: Item? { store.item(itemID) }
    private var list: ItemList? { store.lists.first { $0.id == item?.listId && $0.deletedAt == nil } }
    private var fields: [DatabaseField] { list.map { store.databaseFields(in: $0) } ?? [] }
    var body: some View {
        DatabaseFieldEditor(existingFields: fields, onCreate: { field, raw in
            guard let list else { throw CocoaError(.fileNoSuchFile) }
            var definitions = fields
            if let index = definitions.firstIndex(where: { $0.id == field.id }) { definitions[index] = field }
            else { definitions.append(field) }
            try await store.saveDatabaseFields(definitions, in: list.id)
            if !raw.isEmpty { try await store.updateDatabaseValue(raw, field: field, itemID: itemID) }
        })
    }
}
