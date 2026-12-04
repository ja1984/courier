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
