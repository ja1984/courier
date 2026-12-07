import Foundation

/// The Auth tab: credentials that become a header or query parameter when the request is sent.
/// Every kind's fields are kept, so switching kinds back and forth loses nothing.
public struct RequestAuth: Hashable, Codable, Sendable {
    public enum Kind: String, CaseIterable, Codable, Sendable, Identifiable {
        case none, bearer, basic, apiKey

        public var id: String { rawValue }

        public var title: String {
            switch self {
            case .none: "None"
            case .bearer: "Bearer Token"
            case .basic: "Basic Auth"
            case .apiKey: "API Key"
            }
        }

        /// For the tab label ("Auth · Bearer").
        public var shortTitle: String {
            switch self {
            case .none: "None"
            case .bearer: "Bearer"
            case .basic: "Basic"
            case .apiKey: "API Key"
            }
        }
    }

    public enum Location: String, CaseIterable, Codable, Sendable, Identifiable {
        case header, query

        public var id: String { rawValue }
        public var title: String { self == .header ? "Header" : "Query Param" }
    }

    public var kind: Kind
    public var token: String
    public var username: String
    public var password: String
    public var apiKeyName: String
    public var apiKeyValue: String
    public var apiKeyLocation: Location

    public init(
        kind: Kind = .none,
        token: String = "",
        username: String = "",
        password: String = "",
        apiKeyName: String = "X-API-Key",
        apiKeyValue: String = "",
        apiKeyLocation: Location = .header
    ) {
        self.kind = kind
        self.token = token
        self.username = username
        self.password = password
        self.apiKeyName = apiKeyName
        self.apiKeyValue = apiKeyValue
        self.apiKeyLocation = apiKeyLocation
    }

    public static func bearer(_ token: String) -> RequestAuth { RequestAuth(kind: .bearer, token: token) }
    public static func basic(_ username: String, _ password: String) -> RequestAuth {
        RequestAuth(kind: .basic, username: username, password: password)
    }
    public static func apiKey(_ name: String, _ value: String, in location: Location = .header) -> RequestAuth {
        RequestAuth(kind: .apiKey, apiKeyName: name, apiKeyValue: value, apiKeyLocation: location)
    }

    /// The header or query parameter this auth adds, or nil when it adds nothing.
    public var credential: (location: Location, name: String, value: String)? {
        switch kind {
        case .none:
            return nil
        case .bearer:
            let token = token.trimmed
            return token.isEmpty ? nil : (.header, "Authorization", "Bearer \(token)")
        case .basic:
            guard !username.isEmpty || !password.isEmpty else { return nil }
            return (.header, "Authorization", "Basic " + Data("\(username):\(password)".utf8).base64EncodedString())
        case .apiKey:
            let name = apiKeyName.trimmed
            return name.isEmpty ? nil : (apiKeyLocation, name, apiKeyValue)
        }
    }

    /// Without secret values, for exports that are safe to share.
    public var withoutSecrets: RequestAuth {
        var copy = self
        copy.token = ""
        copy.password = ""
        copy.apiKeyValue = ""
        return copy
    }

    /// Tolerates files with missing fields.
    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let defaults = RequestAuth()
        kind = (try? container.decodeIfPresent(Kind.self, forKey: .kind)) ?? defaults.kind
        token = try container.decodeIfPresent(String.self, forKey: .token) ?? defaults.token
        username = try container.decodeIfPresent(String.self, forKey: .username) ?? defaults.username
        password = try container.decodeIfPresent(String.self, forKey: .password) ?? defaults.password
        apiKeyName = try container.decodeIfPresent(String.self, forKey: .apiKeyName) ?? defaults.apiKeyName
        apiKeyValue = try container.decodeIfPresent(String.self, forKey: .apiKeyValue) ?? defaults.apiKeyValue
        apiKeyLocation = (try? container.decodeIfPresent(Location.self, forKey: .apiKeyLocation)) ?? defaults.apiKeyLocation
    }
}

extension RequestSpec {
    /// An enabled header or query param with the same name as the auth's, which then takes precedence.
    public var authIsOverridden: Bool {
        guard let credential = auth.credential else { return false }
        // The query as it's sent: what's in the URL.
        let rows = credential.location == .header ? enabledHeaders : URLQuery.params(from: url)
        return rows.contains { $0.key.trimmed.caseInsensitiveCompare(credential.name) == .orderedSame }
    }

    /// The request with its auth turned into a header or query param (unless one with that name
    /// is already set, which wins) and the Auth tab cleared. Applying it twice changes nothing.
    public func applyingAuth() -> RequestSpec {
        var spec = self
        spec.auth.kind = .none
        guard let credential = auth.credential, !authIsOverridden else { return spec }
        switch credential.location {
        case .header:
            spec.headers.append(KeyValue(credential.name, credential.value))
        case .query:
            spec.setParams(
                URLQuery.params(from: spec.url) + [KeyValue(credential.name, credential.value)]
                    + spec.params.filter { !$0.isEnabled }
            )
        }
        return spec
    }
}
