import Foundation
import Testing
@testable import CourierCore

@Suite struct RequestAuthTests {
    private func spec(_ auth: RequestAuth, headers: [KeyValue] = []) -> RequestSpec {
        RequestSpec(url: "https://api.test/items?page=1", headers: headers, auth: auth)
    }

    @Test func bearerAddsAuthorizationHeader() {
        let applied = spec(.bearer(" abc ")).applyingAuth()
        #expect(applied.effectiveHeaders.map(\.name) == ["Authorization"])
        #expect(applied.effectiveHeaders.first?.value == "Bearer abc")
        #expect(applied.auth.kind == .none)
    }

    @Test func basicEncodesCredentials() {
        let applied = spec(.basic("ada", "pä:ss")).applyingAuth()
        #expect(applied.effectiveHeaders.first?.value == "Basic " + Data("ada:pä:ss".utf8).base64EncodedString())
    }

    @Test func apiKeyGoesInHeaderOrQuery() {
        #expect(spec(.apiKey("X-API-Key", "k1")).applyingAuth().effectiveHeaders.map(\.value) == ["k1"])
        let query = spec(.apiKey("api_key", "a b", in: .query)).applyingAuth()
        #expect(query.url == "https://api.test/items?page=1&api_key=a%20b")
        #expect(query.headers.isEmpty)
    }

    @Test func emptyCredentialsAddNothing() {
        #expect(spec(.bearer("  ")).applyingAuth().headers.isEmpty)
        #expect(spec(.basic("", "")).applyingAuth().headers.isEmpty)
        #expect(spec(.apiKey(" ", "v")).applyingAuth().headers.isEmpty)
        #expect(spec(RequestAuth(kind: .none, token: "abc")).applyingAuth().headers.isEmpty)
    }

    @Test func explicitHeaderWins() {
        let request = spec(.bearer("abc"), headers: [KeyValue("authorization", "Bearer mine")])
        #expect(request.authIsOverridden)
        #expect(request.applyingAuth().effectiveHeaders.map(\.value) == ["Bearer mine"])
        // A disabled header doesn't count.
        let disabled = spec(.bearer("abc"), headers: [KeyValue("Authorization", "Bearer mine", isEnabled: false)])
        #expect(!disabled.authIsOverridden)
        #expect(disabled.applyingAuth().effectiveHeaders.map(\.value) == ["Bearer abc"])
    }

    @Test func applyingTwiceChangesNothing() {
        let once = spec(.apiKey("api_key", "k", in: .query)).applyingAuth()
        #expect(once.applyingAuth() == once)
    }

    @Test func requestsAndExportsIncludeAuth() throws {
        let request = spec(.bearer("abc"))
        let urlRequest = try HTTPClient.makeURLRequest(from: request)
        #expect(urlRequest.value(forHTTPHeaderField: "Authorization") == "Bearer abc")
        #expect(CurlExporter.command(for: request).contains("-H 'Authorization: Bearer abc'"))
        #expect(CodeSnippet.make(.python, for: request).contains(#""Authorization": "Bearer abc""#))
    }

    @Test func authCountsAsAnEdit() {
        let saved = spec(.bearer("abc"))
        var edited = saved
        edited.auth.token = "xyz"
        #expect(!saved.hasSameContent(as: edited))
    }

    @Test func secretsAreLeftOutOfSafeExports() {
        var request = spec(RequestAuth(kind: .basic, token: "t", username: "ada", password: "pw", apiKeyValue: "k"))
        request = CollectionTransfer.withoutSecrets(request)
        #expect(request.auth.username == "ada")
        #expect(request.auth.password.isEmpty && request.auth.token.isEmpty && request.auth.apiKeyValue.isEmpty)
    }

    @Test func decodesSpecsSavedWithoutAuth() throws {
        let json = #"{"method":"GET","url":"https://a.test","params":[],"headers":[],"bodyKind":"none","bodyText":"","formFields":[]}"#
        let decoded = try JSONDecoder().decode(RequestSpec.self, from: Data(json.utf8))
        #expect(decoded.auth == RequestAuth())
    }

    @Test func roundTripsThroughJSON() throws {
        let original = spec(.apiKey("k", "v", in: .query))
        let decoded = try JSONDecoder().decode(RequestSpec.self, from: JSONEncoder().encode(original))
        #expect(decoded == original)
    }
}
