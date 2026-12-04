import CourierCore
import SwiftUI

/// The request's Auth tab: bearer token, basic auth or an API key.
struct AuthEditor: View {
    @Binding var spec: RequestSpec

    private var auth: Binding<RequestAuth> { $spec.auth }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Picker("Auth type", selection: auth.kind) {
                ForEach(RequestAuth.Kind.allCases) { kind in
                    Text(kind.title).tag(kind)
                }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .fixedSize()

            switch spec.auth.kind {
            case .none:
                Text("This request doesn't send any credentials.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            case .bearer:
                fields {
                    row("Token") { SecretField("Token", text: auth.token) }
                }
                note("Sent as “Authorization: Bearer …”.")
            case .basic:
                fields {
                    row("Username") {
                        TextField("Username", text: auth.username)
                            .textFieldStyle(.roundedBorder)
                            .font(.system(size: 12, design: .monospaced))
                    }
                    row("Password") { SecretField("Password", text: auth.password) }
                }
                note("Sent as “Authorization: Basic …” with the username and password encoded.")
            case .apiKey:
                fields {
                    row("Key") {
                        TextField("Header or parameter name", text: auth.apiKeyName)
                            .textFieldStyle(.roundedBorder)
                            .font(.system(size: 12, design: .monospaced))
                    }
                    row("Value") { SecretField("Value", text: auth.apiKeyValue) }
                    row("Add to") {
                        Picker("Add to", selection: auth.apiKeyLocation) {
                            ForEach(RequestAuth.Location.allCases) { location in
                                Text(location.title).tag(location)
                            }
                        }
                        .pickerStyle(.segmented)
                        .labelsHidden()
                        .fixedSize()
                    }
                }
            }

            if spec.authIsOverridden, let credential = spec.auth.credential {
                Label(
                    "\(credential.location == .header ? "The Headers tab" : "The Params tab") already sets “\(credential.name)”, so that value is sent instead.",
                    systemImage: "exclamationmark.triangle.fill"
                )
                .font(.caption)
                .foregroundStyle(.orange)
            }
        }
        .frame(maxWidth: 560, alignment: .leading)
    }

    private func fields(@ViewBuilder _ content: () -> some View) -> some View {
        Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 10) {
            content()
        }
    }

    private func row(_ label: String, @ViewBuilder field: () -> some View) -> some View {
        GridRow {
            Text(label)
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
                .gridColumnAlignment(.trailing)
            field()
        }
    }

    private func note(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 11))
            .foregroundStyle(.tertiary)
    }
}

/// A text field for a secret: shown as dots (when "Hide secret header values" is on) until you
/// click the eye, like hidden header values.
struct SecretField: View {
    let title: String
    @Binding var text: String
    @AppStorage(SettingsKey.maskSensitiveHeaders) private var maskSetting = true
    @State private var isRevealed = false

    init(_ title: String, text: Binding<String>) {
        self.title = title
        _text = text
    }

    private var isMasked: Bool { maskSetting && !isRevealed }

    var body: some View {
        HStack(spacing: 6) {
            Group {
                if isMasked {
                    SecureField(title, text: $text)
                } else {
                    TextField(title, text: $text)
                }
            }
            .textFieldStyle(.roundedBorder)
            .font(.system(size: 12, design: .monospaced))

            if maskSetting {
                Button {
                    isRevealed.toggle()
                } label: {
                    Image(systemName: isRevealed ? "eye.slash" : "eye")
                        .frame(width: 18)
                }
                .buttonStyle(.borderless)
                .tooltip(isRevealed ? "Hide \(title.lowercased())" : "Show \(title.lowercased())")
                .accessibilityLabel(isRevealed ? "Hide \(title)" : "Show \(title)")
            }
        }
    }
}
