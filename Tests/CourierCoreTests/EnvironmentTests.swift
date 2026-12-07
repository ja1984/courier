import Foundation
import Testing
@testable import CourierCore

@Suite struct EnvironmentTests {
    private let values = ["baseUrl": "https://api.test", "token": "t0k", "id": "42", "q": "a&b=c"]

    @Test func findsVariableNames() {
        #expect(Variables.names(in: "{{baseUrl}}/users/{{ id }}?x={{id}}") == ["baseUrl", "id"])
        #expect(Variables.names(in: "{{#each items}} {{/each}} {{}} {not}") == [])
        #expect(Variables.names(in: "{{api.v2-key_1}}") == ["api.v2-key_1"])
    }

    @Test func substitutesKnownAndKeepsUnknown() {
        #expect(Variables.substitute("{{baseUrl}}/{{missing}}/{{ id }}", with: values) == "https://api.test/{{missing}}/42")
        // Values aren't expanded again.
        #expect(Variables.substitute("{{a}}", with: ["a": "{{b}}", "b": "x"]) == "{{b}}")
    }

    @Test func environmentValuesUseEnabledRowsAndLastWins() {
        let environment = RequestEnvironment(name: "Dev", variables: [
            KeyValue("host", "one"), KeyValue("host", "two"), KeyValue("off", "x", isEnabled: false), KeyValue(" ", "blank"),
        ])
        #expect(environment.values == ["host": "two"])
    }

    @Test func resolvesEveryPartOfARequest() {
        var spec = RequestSpec(method: .post)
        spec.setURL("{{baseUrl}}/users/{{id}}?expand={{id}}")
        spec.headers = [KeyValue("X-{{id}}", "Bearer {{token}}")]
        spec.cookies = [KeyValue("sid", "{{token}}")]
        spec.bodyKind = .json
        spec.bodyText = #"{"id": {{id}}}"#
        spec.formFields = [KeyValue("f", "{{id}}")]
        spec.auth = RequestAuth(kind: .basic, token: "{{token}}", username: "{{id}}", password: "{{token}}", apiKeyValue: "{{token}}")

        let resolved = spec.resolvingVariables(values)
        #expect(resolved.url == "https://api.test/users/42?expand=42")
        #expect(resolved.headers.first?.key == "X-42")
        #expect(resolved.headers.first?.value == "Bearer t0k")
        #expect(resolved.cookies.first?.value == "t0k")
        #expect(resolved.bodyText == #"{"id": 42}"#)
        #expect(resolved.formFields.first?.value == "42")
        #expect(resolved.auth.username == "42" && resolved.auth.password == "t0k")
        #expect(resolved.auth.token == "t0k" && resolved.auth.apiKeyValue == "t0k")
    }

    @Test func resolvesVariablesTypedInTheParamsTable() {
        var spec = RequestSpec()
        spec.setURL("https://api.test/search")
        spec.setParams([KeyValue("q", "{{q}}"), KeyValue("{{id}}", "1")])
        // The table's braces are percent-encoded in the URL.
        #expect(spec.url.contains("%7B%7Bq%7D%7D"))
        // Values are encoded, so & and = don't break the query.
        #expect(spec.resolvingVariables(values).url == "https://api.test/search?q=a%26b%3Dc&42=1")
        #expect(spec.undefinedURLVariables(in: [:]) == ["q", "id"])
    }

    @Test func plainQueryIsLeftUntouched() {
        let spec = RequestSpec(url: "{{baseUrl}}/x?a=1+2&b=%20")
        #expect(spec.resolvingVariables(values).url == "https://api.test/x?a=1+2&b=%20")
    }

    @Test func listsUndefinedVariablesThatWouldBeSent() {
        var spec = RequestSpec(url: "{{baseUrl}}/users")
        spec.headers = [KeyValue("Authorization", "Bearer {{jwt}}"), KeyValue("X-Off", "{{off}}", isEnabled: false)]
        spec.bodyKind = .text
        spec.bodyText = "{{baseUrl}} {{body}}"
        spec.formFields = [KeyValue("unused", "{{form}}")] // not sent: the body is text
        spec.auth = .bearer("{{token}}")
        #expect(spec.undefinedVariables(in: ["baseUrl": "x"]) == ["jwt", "body", "token"])
        #expect(spec.undefinedURLVariables(in: [:]) == ["baseUrl"])
        #expect(spec.undefinedURLVariables(in: ["baseUrl": "x"]).isEmpty)
    }

    @Test func preparedFillsVariablesThenAppliesAuth() {
        let spec = RequestSpec(url: "{{baseUrl}}/me", auth: .bearer("{{token}}"))
        let prepared = spec.prepared(with: values)
        #expect(prepared.url == "https://api.test/me")
        #expect(prepared.effectiveHeaders.map(\.value) == ["Bearer t0k"])
        #expect(prepared.auth.kind == .none)
    }

    @Test func libraryAddsUniqueNamesAndClearsActiveOnRemove() throws {
        var library = EnvironmentLibrary()
        let first = library.add(RequestEnvironment(name: "Staging"))
        let second = library.add(RequestEnvironment(name: "Staging"))
        library.add(RequestEnvironment(name: "  "))
        #expect(library.environments.map(\.name) == ["Staging", "Staging 2", "New Environment"])

        library.activeID = second
        library.environments[1].variables = [KeyValue("host", "s2")]
        #expect(library.activeValues == ["host": "s2"])

        let duplicated = library.duplicate(second)
        let copy = try #require(duplicated)
        #expect(library.environments.last?.name == "Staging 2 Copy")
        #expect(library.environments.last?.variables.map(\.value) == ["s2"])
        #expect(library.environments.last?.variables.first?.id != library.environments[1].variables.first?.id)

        library.remove(second)
        #expect(library.activeID == nil)
        #expect(library.activeValues.isEmpty)
        #expect(library.environments.map(\.id) == [first, library.environments[1].id, copy])
    }

    @Test func findsEveryOccurrenceWithItsRange() {
        let text = "https://{{baseUrl}}/users/{{ id }}?q=%7B%7Bid%7d%7D&x={{baseUrl}}"
        let found = Variables.occurrences(in: text)
        #expect(found.map(\.name) == ["baseUrl", "id", "id", "baseUrl"])
        #expect(found.map { String(text[$0.range]) } == ["{{baseUrl}}", "{{ id }}", "%7B%7Bid%7d%7D", "{{baseUrl}}"])
    }

    @Test func ignoresTextWithoutVariables() {
        #expect(Variables.occurrences(in: "https://example.com/{a}/{{#each}}").isEmpty)
        #expect(Variables.occurrences(in: "").isEmpty)
    }

    @Test func describesAVariableForHover() {
        let values = ["baseUrl": "api.example.com", "empty": "", "multi": "a\nb"]
        #expect(Variables.describe("baseUrl", values: values, environmentName: "Staging") == "baseUrl = api.example.com")
        #expect(Variables.describe("multi", values: values, environmentName: "Staging") == "multi = a b")
        #expect(Variables.describe("empty", values: values, environmentName: "Staging") == "{{empty}} is empty in “Staging”")
        #expect(Variables.describe("token", values: values, environmentName: "Staging") == "{{token}} isn't defined in “Staging”")
        #expect(Variables.describe("token", values: [:], environmentName: nil) == "{{token}} isn't defined: no environment selected")
    }

    @Test func shortensLongValuesInTheHover() {
        let long = String(repeating: "x", count: 500)
        let text = Variables.describe("v", values: ["v": long], environmentName: nil)
        #expect(text == "v = \(String(repeating: "x", count: 159))…")
    }

    @Test func findsTheUnclosedVariableAtTheEnd() {
        #expect(Variables.partialName(atEndOf: "Bearer {{au")?.prefix == "au")
        #expect(Variables.partialName(atEndOf: "https://{{")?.prefix == "")
        #expect(Variables.partialName(atEndOf: "{{ base")?.prefix == "base")
        #expect(Variables.partialName(atEndOf: "{{baseUrl}}/users") == nil)
        #expect(Variables.partialName(atEndOf: "{{a}} {{b")?.prefix == "b")
        #expect(Variables.partialName(atEndOf: "no braces") == nil)
        #expect(Variables.partialName(atEndOf: "{{a b") == nil)
    }

    @Test func completesVariableNames() {
        let names = ["baseUrl", "authToken", "userId", "tokenTtl"]
        #expect(Variables.matching("tok", in: names) == ["tokenTtl", "authToken"])
        #expect(Variables.matching("", in: names) == names)
        let completions = Variables.completions(for: "Bearer {{AUTH", names: names)
        #expect(completions.map(\.name) == ["authToken"])
        #expect(completions.map(\.text) == ["Bearer {{authToken}}"])
        #expect(Variables.completions(for: "Bearer {{authToken}}", names: names).isEmpty)
    }

    @Test func offersTheActiveEnvironmentsNamesOrAllOfThem() {
        var library = EnvironmentLibrary()
        let staging = library.add(RequestEnvironment(name: "Staging", variables: [
            KeyValue("baseUrl", "s"), KeyValue("token", "t"), KeyValue("off", "x", isEnabled: false),
        ]))
        library.add(RequestEnvironment(name: "Local", variables: [KeyValue("baseUrl", "l"), KeyValue("port", "8080")]))
        #expect(library.completionNames == ["baseUrl", "token", "port"])
        library.activeID = staging
        #expect(library.completionNames == ["baseUrl", "token"])
    }

    @Test func addsAVariableToTheActiveEnvironment() {
        var library = EnvironmentLibrary()
        let local = library.add(RequestEnvironment(name: "Local"))
        let staging = library.add(RequestEnvironment(name: "Staging", variables: [KeyValue("baseUrl", "s")]))
        library.activeID = staging
        #expect(library.addVariable(named: " token ") == staging)
        #expect(library.addVariable(named: "baseUrl") == staging)
        #expect(library.addVariable(named: "") == staging)
        #expect(library.active?.variables.map(\.key) == ["baseUrl", "token"])

        library.activeID = nil
        #expect(library.addVariable(named: "port") == local)
        #expect(library.environments[0].variables.map(\.key) == ["port"])
    }

    @Test func addingAVariableWithNoEnvironmentsCreatesOne() {
        var library = EnvironmentLibrary()
        let id = library.addVariable(named: "baseUrl")
        #expect(library.activeID == id)
        #expect(library.active?.name == "Default")
        #expect(library.active?.variables.map(\.key) == ["baseUrl"])
    }
}
