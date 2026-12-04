import Foundation
import Testing
@testable import CourierCore

@Suite struct CodeSnippetTests {
    private var post: RequestSpec {
        var spec = RequestSpec(method: .post, url: "https://api.example.com/users")
        spec.headers = [KeyValue("Accept", "application/json"), KeyValue("X-Off", "1", isEnabled: false)]
        spec.cookies = [KeyValue("sid", "abc")]
        spec.bodyKind = .json
        spec.bodyText = #"{"name":"Ada"}"#
        return spec
    }

    @Test func fetchForSimpleGet() {
        let spec = RequestSpec(url: "example.com/ping")
        #expect(CodeSnippet.make(.fetch, for: spec) == """
        const response = await fetch("http://example.com/ping");

        console.log(response.status);
        console.log(await response.text());
        """)
    }

    @Test func fetchWithHeadersCookiesAndBody() {
        #expect(CodeSnippet.make(.fetch, for: post) == #"""
        const response = await fetch("https://api.example.com/users", {
          method: "POST",
          headers: {
            "Accept": "application/json",
            "Content-Type": "application/json",
            "Cookie": "sid=abc",
          },
          body: "{\"name\":\"Ada\"}",
        });

        console.log(response.status);
        console.log(await response.text());
        """#)
    }

    @Test func pythonRequests() {
        #expect(CodeSnippet.make(.python, for: post) == #"""
        import requests

        response = requests.request(
            "POST",
            "https://api.example.com/users",
            headers={
                "Accept": "application/json",
                "Content-Type": "application/json",
                "Cookie": "sid=abc",
            },
            data="{\"name\":\"Ada\"}".encode(),
        )

        print(response.status_code)
        print(response.text)
        """#)
    }

    @Test func swiftURLSession() {
        #expect(CodeSnippet.make(.swift, for: post) == #"""
        var request = URLRequest(url: URL(string: "https://api.example.com/users")!)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("sid=abc", forHTTPHeaderField: "Cookie")
        request.httpBody = Data("{\"name\":\"Ada\"}".utf8)

        let (data, response) = try await URLSession.shared.data(for: request)
        print((response as? HTTPURLResponse)?.statusCode ?? 0)
        print(String(decoding: data, as: UTF8.self))
        """#)
    }

    @Test func curlMatchesTheCurlExporter() {
        #expect(CodeSnippet.make(.curl, for: post) == CurlExporter.command(for: post))
    }

    @Test func escapesStringLiterals() {
        let value = "a\"b\\c\nd\te\u{1}f é \u{2028}"
        let backslash = "\\"
        #expect(CodeSnippet.quoted(value) == #""a\"b\\c\nd\te\u0001f é "# + backslash + "u2028\"")
        #expect(CodeSnippet.quoted(value, style: .swift) == #""a\"b\\c\nd\te\u{1}f é "# + backslash + "u{2028}\"")
        // Swift interpolation stays literal text.
        #expect(CodeSnippet.quoted(#"\(x)"#, style: .swift) == #""\\(x)""#)
    }
}
