import Foundation

/// A named set of variables ("Local", "Staging", "Production") used as `{{name}}` in requests.
public struct RequestEnvironment: Identifiable, Hashable, Codable, Sendable {
    public var id: UUID
    public var name: String
    public var variables: [KeyValue]

    public init(id: UUID = UUID(), name: String, variables: [KeyValue] = []) {
        self.id = id
        self.name = name
        self.variables = variables
    }

    /// Enabled variables by name. A later row with the same name wins.
    public var values: [String: String] {
        var result: [String: String] = [:]
        for variable in variables where variable.isEnabled {
            let name = variable.key.trimmed
            if !name.isEmpty { result[name] = variable.value }
        }
        return result
    }
}

/// All environments and which one is active. Pure value logic, so it's easy to test.
public struct EnvironmentLibrary: Hashable, Codable, Sendable {
    public var environments: [RequestEnvironment]
    /// nil for "No Environment".
    public var activeID: UUID?

    public init(environments: [RequestEnvironment] = [], activeID: UUID? = nil) {
        self.environments = environments
        self.activeID = activeID
    }

    public var active: RequestEnvironment? {
        environments.first { $0.id == activeID }
    }

    /// The active environment's variables, or none.
    public var activeValues: [String: String] { active?.values ?? [:] }

    /// Names to offer when typing `{{`: the active environment's, in its order, or with none
    /// active, every environment's, once each.
    public var completionNames: [String] {
        let sources = active.map { [$0] } ?? environments
        var seen = Set<String>()
        return sources.flatMap(\.variables)
            .filter(\.isEnabled)
            .map(\.key.trimmed)
            .filter { !$0.isEmpty && seen.insert($0).inserted }
    }

    /// Adds an environment, renaming it when the name is taken ("Staging 2"). Returns its id.
    @discardableResult
    public mutating func add(_ environment: RequestEnvironment) -> UUID {
        var environment = environment
        environment.name = uniqueName(environment.name.trimmed.isEmpty ? "New Environment" : environment.name.trimmed)
        environments.append(environment)
        return environment.id
    }

    public mutating func duplicate(_ id: UUID) -> UUID? {
        guard let original = environments.first(where: { $0.id == id }) else { return nil }
        let copy = RequestEnvironment(
            name: "\(original.name) Copy",
            variables: original.variables.map { KeyValue($0.key, $0.value, isEnabled: $0.isEnabled) }
        )
        return add(copy)
    }

    /// Adds an empty variable called `name` for "Add Variable" while typing `{{`: to the active
    /// environment, or with none active the first one, or with none at all a new active one.
    /// A name that's already there, or an empty one, adds nothing. Returns the environment's id.
    @discardableResult
    public mutating func addVariable(named name: String) -> UUID {
        let id: UUID
        if let target = activeID ?? environments.first?.id {
            id = target
        } else {
            id = add(RequestEnvironment(name: "Default"))
            activeID = id
        }
        let name = name.trimmed
        guard !name.isEmpty, let index = environments.firstIndex(where: { $0.id == id }),
              !environments[index].variables.contains(where: { $0.key.trimmed == name })
        else { return id }
        environments[index].variables.append(KeyValue(name, ""))
        return id
    }

    public mutating func remove(_ id: UUID) {
        environments.removeAll { $0.id == id }
        if activeID == id { activeID = nil }
    }

    private func uniqueName(_ name: String) -> String {
        let taken = Set(environments.map(\.name))
        guard taken.contains(name) else { return name }
        var n = 2
        while taken.contains("\(name) \(n)") { n += 1 }
        return "\(name) \(n)"
    }
}

/// `{{name}}` placeholders. Names are letters, digits, `_`, `-` and `.`, with optional spaces
/// inside the braces; anything else (like `{{#each}}` in a template body) is left alone.
public enum Variables {
    /// Computed: Regex isn't Sendable, so it can't be a stored static.
    private static var pattern: Regex<(Substring, Substring)> { /\{\{\s*([A-Za-z0-9_.\-]+)\s*\}\}/ }

    /// Names used in the text, in order of first use.
    public static func names(in text: String) -> [String] {
        guard text.contains("{{") else { return [] }
        var seen = Set<String>()
        return text.matches(of: pattern).map { String($0.output.1) }.filter { seen.insert($0).inserted }
    }

    /// One `{{name}}` in a text, where it is. Also matches the percent-encoded form
    /// (`%7B%7Bname%7D%7D`) that variables typed in the Params table take in the URL.
    public struct Occurrence: Hashable, Sendable {
        public let name: String
        public let range: Range<String.Index>
    }

    private static var occurrencePattern: Regex<(Substring, Substring)> {
        /(?:\{\{|%7[Bb]%7[Bb])\s*([A-Za-z0-9_.\-]+)\s*(?:\}\}|%7[Dd]%7[Dd])/
    }

    /// Every variable in the text, in order, repeats included.
    public static func occurrences(in text: String) -> [Occurrence] {
        guard text.contains("{{") || text.range(of: "%7B%7B", options: .caseInsensitive) != nil else { return [] }
        return text.matches(of: occurrencePattern).map { Occurrence(name: String($0.output.1), range: $0.range) }
    }

    /// A `{{` at the end of `text` that isn't closed yet, and the part of a name typed after it:
    /// `"Bearer {{au"` gives the index after `{{` and `"au"`. nil when the text doesn't end in one.
    public static func partialName(atEndOf text: String) -> (start: String.Index, prefix: String)? {
        guard let open = text.range(of: "{{", options: .backwards) else { return nil }
        let typed = text[open.upperBound...]
        let prefix = typed.drop { $0 == " " }
        guard prefix.allSatisfy({ $0.isLetter || $0.isNumber || "_.-".contains($0) }) else { return nil }
        return (open.upperBound, String(prefix))
    }

    /// Names that fit what's been typed after `{{`: those starting with it first, then those
    /// containing it, ignoring case.
    public static func matching(_ prefix: String, in names: [String]) -> [String] {
        guard !prefix.isEmpty else { return names }
        let starts = names.filter { $0.range(of: prefix, options: [.caseInsensitive, .anchored]) != nil }
        let contains = names.filter { !starts.contains($0) && $0.range(of: prefix, options: .caseInsensitive) != nil }
        return starts + contains
    }

    /// For a field being typed in: each name that fits the unclosed `{{` at the end of `text`,
    /// with the field's text once that name is picked (`"Bearer {{authToken}}"`).
    public static func completions(for text: String, names: [String]) -> [(name: String, text: String)] {
        guard let partial = partialName(atEndOf: text) else { return [] }
        let head = text[..<partial.start]
        return matching(partial.prefix, in: names).map { ($0, "\(head)\($0)}}") }
    }

    /// What hovering a variable shows: its value in the active environment, or why there's none.
    public static func describe(_ name: String, values: [String: String], environmentName: String?) -> String {
        let place = environmentName.map { "“\($0)”" }
        guard let value = values[name] else {
            guard let place else { return "{{\(name)}} isn't defined: no environment selected" }
            return "{{\(name)}} isn't defined in \(place)"
        }
        guard !value.isEmpty else { return "{{\(name)}} is empty in \(place ?? "this environment")" }
        var shown = value.replacingOccurrences(of: "\r\n", with: " ").replacingOccurrences(of: "\n", with: " ")
        if shown.count > 160 { shown = "\(shown.prefix(159))…" }
        return "\(name) = \(shown)"
    }

    /// Replaces each known variable with its value; unknown ones stay as written.
    /// Values aren't expanded again, so a value containing `{{x}}` is sent as is.
    public static func substitute(_ text: String, with values: [String: String]) -> String {
        guard text.contains("{{"), !values.isEmpty else { return text }
        return text.replacing(pattern) { match in values[String(match.output.1)] ?? String(match.output.0) }
    }
}

extension RequestSpec {
    /// The request with `{{variables}}` replaced in the URL, params, headers, cookies, body,
    /// form fields and auth. Unknown variables are left as written.
    public func resolvingVariables(_ values: [String: String]) -> RequestSpec {
        guard !values.isEmpty else { return self }
        func resolve(_ text: String) -> String { Variables.substitute(text, with: values) }
        func resolve(_ rows: [KeyValue]) -> [KeyValue] {
            rows.map { row in
                var row = row
                row.key = resolve(row.key)
                row.value = resolve(row.value)
                return row
            }
        }
        var spec = self
        spec.url = Self.resolveURL(url, with: values)
        spec.params = resolve(params)
        spec.headers = resolve(headers)
        spec.cookies = resolve(cookies)
        spec.bodyText = resolve(bodyText)
        spec.formFields = resolve(formFields)
        spec.auth.token = resolve(auth.token)
        spec.auth.username = resolve(auth.username)
        spec.auth.password = resolve(auth.password)
        spec.auth.apiKeyName = resolve(auth.apiKeyName)
        spec.auth.apiKeyValue = resolve(auth.apiKeyValue)
        return spec
    }

    /// Variables typed in the Params table are percent-encoded in the URL (`%7B%7Bid%7D%7D`), and
    /// values can contain `&` or `=`, so a query with variables is rebuilt from its decoded params.
    static func resolveURL(_ url: String, with values: [String: String]) -> String {
        let parts = URLQuery.split(url)
        guard let query = parts.query, query.contains("{{") || query.range(of: "%7B%7B", options: .caseInsensitive) != nil else {
            return Variables.substitute(url, with: values)
        }
        let params = URLQuery.params(from: url).map { param in
            var param = param
            param.key = Variables.substitute(param.key, with: values)
            param.value = Variables.substitute(param.value, with: values)
            return param
        }
        let withoutQuery = Variables.substitute(URLQuery.replacingQuery(in: url, with: []), with: values)
        return URLQuery.replacingQuery(in: withoutQuery, with: params)
    }

    /// Names in the URL, including percent-encoded ones in the query.
    private var urlVariableNames: [String] {
        Variables.names(in: url.removingPercentEncoding ?? url)
    }

    /// Variables the request would send unresolved, in order: those in the URL, enabled headers,
    /// cookies, the body of its kind and the selected auth that `values` doesn't define.
    public func undefinedVariables(in values: [String: String]) -> [String] {
        var names = urlVariableNames
        var texts: [String] = []
        for row in headers + cookies where row.isEnabled { texts += [row.key, row.value] }
        switch bodyKind {
        case .none: break
        case .json, .text: texts.append(bodyText)
        case .form: for row in formFields where row.isEnabled { texts += [row.key, row.value] }
        }
        switch auth.kind {
        case .none: break
        case .bearer: texts.append(auth.token)
        case .basic: texts += [auth.username, auth.password]
        case .apiKey: texts += [auth.apiKeyName, auth.apiKeyValue]
        }
        names += texts.flatMap(Variables.names(in:))
        var seen = Set<String>()
        return names.filter { values[$0] == nil && seen.insert($0).inserted }
    }

    /// Undefined variables in the URL, which make it impossible to send.
    public func undefinedURLVariables(in values: [String: String]) -> [String] {
        urlVariableNames.filter { values[$0] == nil }
    }

    /// What's actually sent or copied: variables filled in, then auth applied.
    public func prepared(with values: [String: String]) -> RequestSpec {
        resolvingVariables(values).applyingAuth()
    }
}
