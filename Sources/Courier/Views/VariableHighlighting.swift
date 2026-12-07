import CourierCore
import SwiftUI

/// The active environment's values, for marking `{{variables}}` in the request's fields.
/// Set by the request workspace; nil elsewhere (like the environment editor, where a value's
/// `{{x}}` is never filled in, so marking it would mislead).
struct RequestVariables: Equatable {
    var values: [String: String]
    var environmentName: String?
    /// Offered when typing `{{` (see `EnvironmentLibrary.completionNames`).
    var names: [String] = []

    init(library: EnvironmentLibrary) {
        values = library.activeValues
        environmentName = library.active?.name
        names = library.completionNames
    }

    /// Variables in `text` the environment doesn't define, in order, once each.
    func undefinedNames(in text: String) -> [String] {
        Variables.names(in: text).filter { values[$0] == nil }
    }

    /// Each variable in `text` with its value, one per line, for hovering a field.
    func describe(_ text: String) -> String {
        Variables.names(in: text)
            .map { Variables.describe($0, values: values, environmentName: environmentName) }
            .joined(separator: "\n")
    }

    /// `text` with each variable tinted: accent color when defined, orange when not.
    func highlighted(_ text: String) -> AttributedString {
        var result = AttributedString()
        var cursor = text.startIndex
        for occurrence in Variables.occurrences(in: text) {
            result += AttributedString(String(text[cursor..<occurrence.range.lowerBound]))
            let color: Color = values[occurrence.name] == nil ? .orange : .accentColor
            var variable = AttributedString(String(text[occurrence.range]))
            variable.foregroundColor = color
            variable.backgroundColor = color.opacity(0.16)
            result += variable
            cursor = occurrence.range.upperBound
        }
        result += AttributedString(String(text[cursor...]))
        return result
    }
}

extension EnvironmentValues {
    @Entry var requestVariables: RequestVariables?
    @Entry var addVariable: AddVariableAction?
}

/// Adds a variable by name to the environment and opens the editor ("Add Variable…").
/// Always equal: there's one store behind it, and a bare closure would redraw every row on each update.
struct AddVariableAction: Equatable {
    let run: (String) -> Void

    func callAsFunction(_ name: String) { run(name) }

    static func == (lhs: Self, rhs: Self) -> Bool { true }
}

extension View {
    /// For a one-line text field: while it isn't being edited, draws its text with the variables
    /// tinted, shows their values on hover, and puts a warning triangle at the end when one isn't
    /// defined. Does nothing for text without variables, or outside a request.
    func highlightsVariables(in text: String, isEditing: Bool) -> some View {
        modifier(VariableHighlightModifier(text: text, isEditing: isEditing))
    }
}

private struct VariableHighlightModifier: ViewModifier {
    let text: String
    let isEditing: Bool
    @Environment(\.requestVariables) private var variables

    /// The same view tree whether or not the text has variables: typing `{{` must not
    /// rebuild the field, or it would lose focus mid-word.
    func body(content: Content) -> some View {
        let active = variables != nil && text.contains("{{")
        let showsStyled = active && !isEditing
        let hasUndefined = active && !(variables?.undefinedNames(in: text).isEmpty ?? true)
        HStack(spacing: 4) {
            content
                // Nearly invisible rather than hidden, so it still takes the click that starts editing.
                .opacity(showsStyled ? 0.02 : 1)
                .overlay(alignment: .leading) {
                    if showsStyled, let variables {
                        Text(variables.highlighted(text))
                            .lineLimit(1)
                            .truncationMode(.tail)
                            .allowsHitTesting(false)
                    }
                }
            if hasUndefined {
                Image(systemName: "exclamationmark.triangle.fill")
                    .font(.system(size: 10))
                    .foregroundStyle(.orange)
                    .accessibilityLabel("Undefined variable")
            }
        }
        .tooltip(active ? variables?.describe(text) ?? "" : "")
    }
}
