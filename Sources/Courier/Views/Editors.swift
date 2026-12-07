import CourierCore
import SwiftUI

/// A key/value table with a section title and a trailing empty row.
/// Typing into the empty row turns it into a real row; a new empty row appears below.
struct KeyValueEditor: View {
    let title: String
    @Binding var items: [KeyValue]
    var note: String?
    /// Hides values of secret-looking keys until hovered or edited (if enabled in Settings).
    var masksSecrets = false
    /// With `masksSecrets`, hides every value rather than only those of secret-looking keys (cookies).
    var masksAllValues = false
    /// Autocomplete for keys, and for values based on the key (headers only).
    var suggestions: HeaderSuggestions?

    /// Id of the trailing placeholder row. When it's edited, the new item takes this id,
    /// so SwiftUI keeps the same row (and keyboard focus) while a fresh placeholder appears.
    @State private var placeholderID = UUID()

    private static let checkboxWidth: CGFloat = 34
    private static let deleteWidth: CGFloat = 30

    private var rows: [KeyValue] { items + [KeyValue(id: placeholderID)] }

    private func binding(for id: UUID) -> Binding<KeyValue> {
        Binding(
            get: { items.first { $0.id == id } ?? KeyValue(id: id) },
            set: { newValue in
                if let index = items.firstIndex(where: { $0.id == id }) {
                    items[index] = newValue
                } else if !newValue.key.isEmpty || !newValue.value.isEmpty {
                    items.append(newValue)
                    placeholderID = UUID()
                }
            }
        )
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline) {
                Text(title)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(.secondary)
                Spacer()
                if let note {
                    Text(note)
                        .font(.system(size: 11))
                        .foregroundStyle(.tertiary)
                }
            }

            ScrollView {
                VStack(spacing: 0) {
                    headerRow
                    ForEach(rows) { row in
                        Divider()
                        KeyValueRow(
                            item: binding(for: row.id),
                            isPlaceholder: row.id == placeholderID,
                            masksSecrets: masksSecrets,
                            masksAllValues: masksAllValues,
                            suggestions: suggestions,
                            usedKeys: Set(items.lazy.filter { $0.id != row.id }.map(\.key)),
                            onDelete: { items.removeAll { $0.id == row.id } }
                        )
                    }
                }
                .overlay(
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .strokeBorder(Color.primary.opacity(0.12))
                )
                .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                .padding(1)
            }
            .scrollBounceBehavior(.basedOnSize)
        }
    }

    private var headerRow: some View {
        HStack(spacing: 0) {
            Color.clear.frame(width: Self.checkboxWidth)
            Divider()
            Text("Key").frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 10)
            Divider()
            Text("Value").frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 10)
            Color.clear.frame(width: Self.deleteWidth)
        }
        .font(.system(size: 12, weight: .semibold))
        .foregroundStyle(.secondary)
        .frame(height: 30)
        .background(Color.primary.opacity(0.025))
    }

    fileprivate static func columns(checkbox: some View, key: some View, value: some View, delete: some View) -> some View {
        HStack(spacing: 0) {
            checkbox.frame(width: checkboxWidth)
            Divider()
            key.frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 10)
            Divider()
            value.frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 10)
            delete.frame(width: deleteWidth)
        }
        .frame(height: 30)
    }
}

/// One autocomplete row in a table cell: a header name or value, or a `{{variable}}` with its value.
private struct CellSuggestion: Identifiable, Hashable {
    let label: String
    var detail = ""
    /// The cell's whole text once this is picked.
    let completion: String
    /// "Add Variable…": shown last, and picking it runs an action.
    var isAction = false
    var id: String { completion }

    /// Suggestions can only put text in the field, so "Add Variable…" puts its text followed by
    /// this invisible character, which the row spots, removes, and takes as the click.
    static let actionMarker: Character = "\u{2063}"

    init(label: String, detail: String, completion: String, isAction: Bool = false) {
        self.label = label
        self.detail = detail
        self.completion = completion
        self.isAction = isAction
    }

    init(plain text: String) {
        self.init(label: text, detail: "", completion: text)
    }

    var row: some View {
        HStack {
            if isAction {
                Label(label, systemImage: "plus")
            } else {
                Text(label)
            }
            if !detail.isEmpty {
                Spacer()
                Text(detail).foregroundStyle(.secondary).lineLimit(1)
            }
        }
        .textInputCompletion(completion)
    }
}

private struct KeyValueRow: View {
    @Binding var item: KeyValue
    let isPlaceholder: Bool
    let masksSecrets: Bool
    let masksAllValues: Bool
    let suggestions: HeaderSuggestions?
    let usedKeys: Set<String>
    let onDelete: () -> Void
    @State private var isHovering = false
    /// Only hovering the value itself reveals it, not the rest of the row.
    @State private var isHoveringValue = false
    @FocusState private var valueIsFocused: Bool
    @FocusState private var keyIsFocused: Bool
    @AppStorage(SettingsKey.maskSensitiveHeaders) private var maskSetting = true
    @Environment(\.requestVariables) private var variables
    @Environment(\.addVariable) private var addVariable

    /// A value that uses a variable isn't masked: the secret lives in the environment, and
    /// `{{authToken}}` is more useful to see than dots.
    private var isMasked: Bool {
        masksSecrets && maskSetting && !isHoveringValue && !valueIsFocused
            && !item.value.isEmpty && (masksAllValues || SensitiveHeaders.isSensitive(item.key))
            && !(variables != nil && !Variables.names(in: item.value).isEmpty)
    }

    private var keySuggestions: [CellSuggestion] {
        guard keyIsFocused else { return [] }
        if let variable = variableSuggestions(for: item.key) { return variable }
        guard let suggestions else { return [] }
        return suggestions.names(matching: item.key, excluding: usedKeys).map(CellSuggestion.init(plain:))
    }

    private var valueSuggestions: [CellSuggestion] {
        guard valueIsFocused else { return [] }
        if let variable = variableSuggestions(for: item.value) { return variable }
        guard let suggestions else { return [] }
        return suggestions.values(for: item.key, matching: item.value).map(CellSuggestion.init(plain:))
    }

    /// While a `{{` at the end is open: the environment's variables, each with its value, then
    /// "Add Variable…". nil otherwise, so the header suggestions show instead.
    private func variableSuggestions(for text: String) -> [CellSuggestion]? {
        guard let variables, let partial = Variables.partialName(atEndOf: text) else { return nil }
        var suggestions = Variables.completions(for: text, names: variables.names).map { completion in
            let value = variables.values[completion.name]
            let detail: String = switch value {
            case nil: variables.environmentName == nil ? "" : "not defined"
            case let value?: value.isEmpty ? "empty" : String(value.prefix(40))
            }
            return CellSuggestion(label: completion.name, detail: detail, completion: completion.text)
        }
        if addVariable != nil, !variables.names.contains(partial.prefix) {
            // With a name typed, picking it also closes the braces around that name.
            let finished = partial.prefix.isEmpty ? text : "\(text[..<partial.start])\(partial.prefix)}}"
            suggestions.append(CellSuggestion(
                label: partial.prefix.isEmpty ? "Add Variable…" : "Add “\(partial.prefix)”…",
                detail: variables.environmentName ?? "",
                completion: finished + String(CellSuggestion.actionMarker),
                isAction: true
            ))
        }
        return suggestions
    }

    /// Runs "Add Variable…" when its marker shows up in the cell's text (see `CellSuggestion.actionMarker`).
    private func handleAddVariable(in text: Binding<String>) {
        guard text.wrappedValue.contains(CellSuggestion.actionMarker) else { return }
        let cleaned = text.wrappedValue.filter { $0 != CellSuggestion.actionMarker }
        text.wrappedValue = cleaned
        // The name just closed at the end, if one was typed.
        let name = Variables.occurrences(in: cleaned).last.flatMap { $0.range.upperBound == cleaned.endIndex ? $0.name : nil }
        addVariable?(name ?? "")
    }

    /// "Add Variable…" last. No separator: the suggestion list draws a `Divider` as a stray line.
    private func suggestionList(_ suggestions: [CellSuggestion]) -> some View {
        ForEach(suggestions.filter { !$0.isAction } + suggestions.filter(\.isAction)) { $0.row }
    }

    var body: some View {
        KeyValueEditor.columns(
            checkbox: Group {
                if isPlaceholder {
                    Color.clear
                } else {
                    Toggle("Enabled", isOn: $item.isEnabled)
                        .toggleStyle(.checkbox)
                        .labelsHidden()
                        .help(item.isEnabled ? "Included. Click to disable." : "Excluded. Click to enable.")
                }
            },
            key: TextField("Key", text: $item.key)
                .textFieldStyle(.plain)
                .focused($keyIsFocused)
                .textInputSuggestions { suggestionList(keySuggestions) }
                .onChange(of: item.key) { handleAddVariable(in: $item.key) }
                .highlightsVariables(in: item.key, isEditing: keyIsFocused)
                .opacity(item.isEnabled || isPlaceholder ? 1 : 0.45),
            value: TextField("Value", text: $item.value)
                .textFieldStyle(.plain)
                .focused($valueIsFocused)
                .textInputSuggestions { suggestionList(valueSuggestions) }
                .onChange(of: item.value) { handleAddVariable(in: $item.value) }
                .highlightsVariables(in: item.value, isEditing: valueIsFocused)
                // The field stays in place (keeping layout and focus); the mask just covers it.
                .opacity(isMasked ? 0 : 1)
                .overlay(alignment: .leading) {
                    if isMasked {
                        Text(SensitiveHeaders.mask)
                            .foregroundStyle(.secondary)
                            .allowsHitTesting(false)
                            .accessibilityLabel("Hidden value")
                    }
                }
                .help(isMasked ? (masksAllValues ? "Hidden. Hover to show." : "Hidden because “\(item.key)” looks like a secret. Hover to show.") : "")
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
                .onHover { isHoveringValue = $0 }
                .opacity(item.isEnabled || isPlaceholder ? 1 : 0.45),
            delete: Group {
                if isPlaceholder {
                    Color.clear
                } else {
                    Button(action: onDelete) {
                        Image(systemName: "trash")
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                    }
                    .buttonStyle(.borderless)
                    .opacity(isHovering ? 1 : 0)
                    .tooltip("Remove \(item.key.isEmpty ? "this row" : "“\(item.key)”")")
                    .accessibilityLabel("Remove \(item.key.isEmpty ? "row" : item.key)")
                }
            }
        )
        .font(.system(size: 12))
        .background(isHovering && !isPlaceholder ? Color.primary.opacity(0.03) : .clear)
        // The whole row counts for hover, including the (transparent, so otherwise ignored) trash column.
        .contentShape(Rectangle())
        .onHover { isHovering = $0 }
    }
}

struct BodyEditor: View {
    @Binding var spec: RequestSpec

    private var jsonIsInvalid: Bool {
        spec.bodyKind == .json && !spec.bodyText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && !JSONFormatter.isValid(spec.bodyText)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Picker("Body type", selection: $spec.bodyKind) {
                    ForEach(BodyKind.allCases) { kind in
                        Text(kind.title).tag(kind)
                    }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .fixedSize()
                .help("Body type. Content-Type is set automatically unless you add it in Headers.")

                Spacer()

                if jsonIsInvalid {
                    Label("Invalid JSON", systemImage: "exclamationmark.triangle.fill")
                        .font(.caption)
                        .foregroundStyle(.orange)
                }
                if spec.bodyKind == .json {
                    Button("Beautify") {
                        if let pretty = JSONFormatter.prettyPrinted(spec.bodyText) { spec.bodyText = pretty }
                    }
                    .controlSize(.small)
                    .disabled(jsonIsInvalid || spec.bodyText.isEmpty)
                    .tooltip(jsonIsInvalid ? "Fix the JSON before formatting it" : "Re-indent the JSON body")
                }
            }

            switch spec.bodyKind {
            case .none:
                Text("This request has no body.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            case .json, .text:
                CodeTextView(text: $spec.bodyText, isEditable: true, language: spec.bodyKind == .json ? .json : .plain)
                    .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .strokeBorder(Color.primary.opacity(0.12))
                    )
            case .form:
                KeyValueEditor(title: "Form Fields", items: $spec.formFields)
            }
        }
    }
}
