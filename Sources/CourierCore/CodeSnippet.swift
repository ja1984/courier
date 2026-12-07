import Foundation

/// Languages a request can be copied as.
public enum SnippetLanguage: String, CaseIterable, Identifiable, Sendable {
    case curl, fetch, python, swift

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .curl: "cURL"
        case .fetch: "JavaScript (fetch)"
        case .python: "Python (requests)"
        case .swift: "Swift (URLSession)"
        }
    }
}

/// Turns a request into code that sends it. Headers, the request's own cookies and the body
/// are included, the same as Copy as cURL.
public enum CodeSnippet {
    public static func make(_ language: SnippetLanguage, for spec: RequestSpec) -> String {
        let spec = spec.applyingAuth()
        return switch language {
        case .curl: CurlExporter.command(for: spec)
        case .fetch: fetch(spec)
        case .python: python(spec)
        case .swift: swift(spec)
        }
    }

    /// What's sent: headers except Cookie, then one Cookie header for the request's own cookies.
    private static func headers(_ spec: RequestSpec) -> [(name: String, value: String)] {
        var result = spec.effectiveHeaders.filter { $0.name.caseInsensitiveCompare("Cookie") != .orderedSame }
        let cookies = spec.requestCookies
        if !cookies.isEmpty { result.append((name: "Cookie", value: CookiePair.header(cookies))) }
        return result
    }

    /// Same default as sending: no scheme means http://.
    private static func url(_ spec: RequestSpec) -> String {
        let raw = spec.url.trimmed
        return raw.contains("://") || raw.isEmpty ? raw : "http://" + raw
    }

    private static func fetch(_ spec: RequestSpec) -> String {
        var options: [String] = []
        if spec.method != .get { options.append("  method: \(quoted(spec.method.rawValue)),") }
        let headers = headers(spec)
        if !headers.isEmpty {
            options.append("  headers: {")
            options += headers.map { "    \(quoted($0.name)): \(quoted($0.value))," }
            options.append("  },")
        }
        if let body = spec.encodedBody { options.append("  body: \(quoted(body)),") }

        let call = options.isEmpty
            ? "const response = await fetch(\(quoted(url(spec))));"
            : "const response = await fetch(\(quoted(url(spec))), {\n\(options.joined(separator: "\n"))\n});"
        return call + "\n\nconsole.log(response.status);\nconsole.log(await response.text());"
    }

    private static func python(_ spec: RequestSpec) -> String {
        var arguments = ["    \(quoted(spec.method.rawValue)),", "    \(quoted(url(spec))),"]
        let headers = headers(spec)
        if !headers.isEmpty {
            arguments.append("    headers={")
            arguments += headers.map { "        \(quoted($0.name)): \(quoted($0.value))," }
            arguments.append("    },")
        }
        if let body = spec.encodedBody { arguments.append("    data=\(quoted(body)).encode(),") }
        return """
        import requests

        response = requests.request(
        \(arguments.joined(separator: "\n"))
        )

        print(response.status_code)
        print(response.text)
        """
    }

    private static func swift(_ spec: RequestSpec) -> String {
        var lines = ["var request = URLRequest(url: URL(string: \(quoted(url(spec), style: .swift)))!)"]
        if spec.method != .get { lines.append("request.httpMethod = \(quoted(spec.method.rawValue, style: .swift))") }
        lines += headers(spec).map {
            "request.setValue(\(quoted($0.value, style: .swift)), forHTTPHeaderField: \(quoted($0.name, style: .swift)))"
        }
        if let body = spec.encodedBody { lines.append("request.httpBody = Data(\(quoted(body, style: .swift)).utf8)") }
        lines += [
            "",
            "let (data, response) = try await URLSession.shared.data(for: request)",
            "print((response as? HTTPURLResponse)?.statusCode ?? 0)",
            "print(String(decoding: data, as: UTF8.self))",
        ]
        return lines.joined(separator: "\n")
    }

    enum QuoteStyle {
        /// JavaScript and Python: \uXXXX for other control characters.
        case cLike
        /// Swift: \u{XX}.
        case swift
    }

    /// A double-quoted string literal, escaped for the language.
    static func quoted(_ value: String, style: QuoteStyle = .cLike) -> String {
        var result = "\""
        for scalar in value.unicodeScalars {
            switch scalar {
            case "\\": result += "\\\\"
            case "\"": result += "\\\""
            case "\n": result += "\\n"
            case "\r": result += "\\r"
            case "\t": result += "\\t"
            case _ where scalar.value < 0x20 || scalar.value == 0x7F || scalar == "\u{2028}" || scalar == "\u{2029}":
                let hex = String(scalar.value, radix: 16, uppercase: true)
                result += style == .swift ? "\\u{\(hex)}" : "\\u" + String(repeating: "0", count: max(0, 4 - hex.count)) + hex
            default:
                result.unicodeScalars.append(scalar)
            }
        }
        return result + "\""
    }
}
