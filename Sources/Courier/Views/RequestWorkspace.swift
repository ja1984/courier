import CourierCore
import SwiftUI

private enum RequestSection: String, CaseIterable, Identifiable {
    case params, auth, headers, cookies, body
    var id: String { rawValue }
}

struct RequestWorkspace: View {
    @Bindable var tab: RequestTab
    let store: AppStore
    @State private var section: RequestSection

    init(tab: RequestTab, store: AppStore) {
        self.tab = tab
        self.store = store
        _section = State(initialValue: tab.spec.bodyKind == .none ? .params : .body)
    }

    private var paramsBinding: Binding<[KeyValue]> {
        Binding(get: { tab.spec.params }, set: { tab.spec.setParams($0) })
    }

    /// Built-in headers plus the ones you've used in history and collections.
    private var headerSuggestions: HeaderSuggestions {
        HeaderSuggestions(
            learnedFrom: store.history.map(\.spec)
                + store.library.collections.flatMap { $0.requests.map(\.spec) }
        )
    }

    var body: some View {
        VSplitView {
            VStack(alignment: .leading, spacing: 10) {
                URLBar(tab: tab, store: store)
                let undefined = tab.spec.undefinedVariables(in: store.environments.activeValues)
                if !undefined.isEmpty {
                    UndefinedVariablesNotice(
                        names: undefined,
                        environmentName: store.environments.active?.name,
                        onManage: { store.isManagingEnvironments = true }
                    )
                    .padding(.leading, 14)
                }
                TabSwitcher(
                    selection: $section,
                    items: RequestSection.allCases.map { TabSwitcher.Item(value: $0, title: label(for: $0)) }
                )
                .accessibilityLabel("Request section")

                Group {
                    switch section {
                    case .params:
                        KeyValueEditor(title: "Query Params", items: paramsBinding)
                    case .headers:
                        KeyValueEditor(
                            title: "Headers",
                            items: $tab.spec.headers,
                            note: "Content-Type is added automatically for bodies",
                            masksSecrets: true,
                            suggestions: headerSuggestions
                        )
                    case .auth:
                        AuthEditor(spec: $tab.spec)
                    case .cookies:
                        CookiesEditor(tab: tab, store: store)
                    case .body:
                        BodyEditor(spec: $tab.spec)
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                .environment(\.requestVariables, RequestVariables(library: store.environments))
                .environment(\.addVariable, AddVariableAction { store.addVariable(named: $0) })
            }
            .padding(14)
            .frame(minHeight: 200, idealHeight: 300)
            .background(Theme.content)

            ResponsePanel(tab: tab)
                .frame(minHeight: 200)
        }
        // Persisting is a side effect of editing, so it can't be a computed value.
        .onChange(of: tab.spec) { store.scheduleTabsSave() }
    }

    private func label(for item: RequestSection) -> String {
        switch item {
        case .params:
            let count = tab.spec.params.filter { $0.isEnabled && !$0.key.isEmpty }.count
            return count > 0 ? "Params (\(count))" : "Params"
        case .auth:
            return tab.spec.auth.kind == .none ? "Auth" : "Auth · \(tab.spec.auth.kind.shortTitle)"
        case .headers:
            let count = tab.spec.enabledHeaders.count
            return count > 0 ? "Headers (\(count))" : "Headers"
        case .cookies:
            let count = CookiesEditor.sentCount(spec: tab.spec, store: store)
            return count > 0 ? "Cookies (\(count))" : "Cookies"
        case .body:
            return tab.spec.bodyKind == .none ? "Body" : "Body · \(tab.spec.bodyKind.title)"
        }
    }
}

private struct URLBar: View {
    @Bindable var tab: RequestTab
    let store: AppStore
    @State private var isURLFocused = false
    @State private var didCopy = false

    private var isURLEmpty: Bool { tab.spec.url.trimmingCharacters(in: .whitespaces).isEmpty }

    private var methods: [HTTPMethod] {
        HTTPMethod.common.contains(tab.spec.method) ? HTTPMethod.common : HTTPMethod.common + [tab.spec.method]
    }

    var body: some View {
        HStack(spacing: 10) {
            HStack(spacing: 0) {
                Menu {
                    ForEach(methods) { method in
                        Button(method.rawValue) { tab.spec.method = method }
                    }
                } label: {
                    MethodLabel(method: tab.spec.method, size: 13)
                }
                .menuStyle(.button)
                .buttonStyle(.borderless)
                .fixedSize()
                .padding(.leading, 12)
                .tooltip("HTTP method")
                .accessibilityLabel("HTTP method \(tab.spec.method.rawValue)")

                Divider()
                    .frame(height: 18)
                    .padding(.horizontal, 10)

                VariableURLField(
                    text: Binding(get: { tab.spec.url }, set: { tab.updateURL($0) }),
                    isFocused: $isURLFocused,
                    placeholder: "Enter a URL or paste a cURL command",
                    values: store.environments.activeValues,
                    environmentName: store.environments.active?.name,
                    completionNames: store.environments.completionNames,
                    focusOnAppear: tab.spec.url.isEmpty,
                    onSubmit: { store.send(tab) }
                )
                .frame(height: VariableURLField.height)
                .padding(.trailing, 10)
            }
            .padding(.vertical, 8)
            .padding(.horizontal, 4)
            .background(Capsule().fill(Color(nsColor: .textBackgroundColor)))
            .overlay(
                Capsule().strokeBorder(isURLFocused ? Color.accentColor : Color.primary.opacity(0.15), lineWidth: 1)
            )
            // Soft outer ring like the system focus ring.
            .background(
                Capsule()
                    .stroke(Color.accentColor.opacity(isURLFocused ? 0.3 : 0), lineWidth: 3.5)
                    .padding(-1.5)
            )
            .animation(.easeOut(duration: 0.15), value: isURLFocused)

            if tab.isLoading {
                Button("Cancel", role: .cancel) { tab.cancel() }
                    .controlSize(.large)
                    .tooltip("Cancel request (⌘.)")
            } else {
                Button {
                    store.send(tab)
                } label: {
                    Label("Send", systemImage: "paperplane.fill")
                        .frame(minWidth: 60)
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
                .disabled(isURLEmpty)
                .tooltip(isURLEmpty ? "Enter a URL to send" : "Send request (⌘↩)")
            }

            // Click copies cURL; the arrow offers the other languages.
            Menu {
                ForEach(SnippetLanguage.allCases) { language in
                    Button("Copy as \(language.title)") { copy(as: language) }
                }
            } label: {
                Image(systemName: didCopy ? "checkmark" : "terminal")
                    .contentTransition(.symbolEffect(.replace))
                    .frame(width: 20)
            } primaryAction: {
                copy(as: .curl)
            }
            .menuIndicator(.visible)
            .controlSize(.large)
            .fixedSize()
            .disabled(isURLEmpty)
            .tooltip(didCopy ? "Copied ✓" : "Copy as cURL (⇧⌘C)")
            .accessibilityLabel(didCopy ? "Copied" : "Copy as cURL")
            .accessibilityHint("Open the menu to copy as JavaScript, Python or Swift")
            // Reverts the checkmark; cancelled automatically if the view goes away.
            .task(id: didCopy) {
                guard didCopy else { return }
                try? await Task.sleep(for: .seconds(1.5))
                didCopy = false
            }
        }
    }

    private func copy(as language: SnippetLanguage) {
        store.copy(tab.spec, as: language)
        didCopy = true
    }
}
