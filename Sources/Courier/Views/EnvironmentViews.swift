import CourierCore
import SwiftUI

/// Toolbar menu: pick the active environment, or manage them.
struct EnvironmentMenu: View {
    @Bindable var store: AppStore

    var body: some View {
        Menu {
            Picker("Environment", selection: $store.environments.activeID) {
                Text("No Environment").tag(UUID?.none)
                if !store.environments.environments.isEmpty {
                    Divider()
                }
                ForEach(store.environments.environments) { environment in
                    Text(environment.name).tag(UUID?.some(environment.id))
                }
            }
            .pickerStyle(.inline)
            .labelsHidden()
            Divider()
            Button("Manage Environments…") { store.isManagingEnvironments = true }
        } label: {
            Label(store.environments.active?.name ?? "No Environment", systemImage: "square.stack.3d.up")
                .labelStyle(.titleAndIcon)
        }
        .fixedSize()
        .tooltip("Environment: the values used for {{variables}} in requests")
        .accessibilityLabel("Environment: \(store.environments.active?.name ?? "none")")
    }
}

/// Create, rename, delete and edit environments and their variables.
struct ManageEnvironmentsSheet: View {
    @Bindable var store: AppStore
    @Environment(\.dismiss) private var dismiss
    @State private var selectedID: UUID?
    @State private var isConfirmingDelete = false

    private var selectedIndex: Int? {
        store.environments.environments.firstIndex { $0.id == selectedID }
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 0) {
                list
                    .frame(width: 200)
                Divider()
                detail
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            }
            Divider()
            HStack {
                Text("Use variables as {{name}} in the URL, params, headers, cookies, body and auth.")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                Spacer()
                Button("Done") { dismiss() }
                    .keyboardShortcut(.defaultAction)
            }
            .padding(12)
        }
        .frame(width: 720, height: 460)
        .onAppear {
            selectedID = store.environments.activeID ?? store.environments.environments.first?.id
        }
        .confirmationDialog(
            "Delete “\(selectedIndex.map { store.environments.environments[$0].name } ?? "")”?",
            isPresented: $isConfirmingDelete
        ) {
            Button("Delete Environment", role: .destructive) { deleteSelected() }
        } message: {
            Text("Its variables are deleted too. This can't be undone.")
        }
    }

    private var list: some View {
        VStack(spacing: 0) {
            List(selection: $selectedID) {
                ForEach(store.environments.environments) { environment in
                    HStack {
                        Text(environment.name).lineLimit(1)
                        Spacer()
                        if environment.id == store.environments.activeID {
                            Image(systemName: "checkmark")
                                .font(.system(size: 10, weight: .semibold))
                                .foregroundStyle(.secondary)
                                .accessibilityLabel("Active")
                        }
                    }
                    .tag(environment.id)
                    .contextMenu {
                        Button("Use This Environment") { store.environments.activeID = environment.id }
                        Button("Duplicate") { selectedID = store.environments.duplicate(environment.id) }
                        Divider()
                        Button("Delete…") {
                            selectedID = environment.id
                            isConfirmingDelete = true
                        }
                    }
                }
            }
            .listStyle(.sidebar)
            .overlay {
                if store.environments.environments.isEmpty {
                    Text("No environments")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
            }
            Divider()
            HStack(spacing: 2) {
                Button {
                    selectedID = store.environments.add(RequestEnvironment(name: "New Environment"))
                } label: {
                    Image(systemName: "plus").frame(width: 22, height: 20)
                }
                .tooltip("New environment")
                .accessibilityLabel("New environment")
                Button {
                    isConfirmingDelete = true
                } label: {
                    Image(systemName: "minus").frame(width: 22, height: 20)
                }
                .disabled(selectedIndex == nil)
                .tooltip("Delete environment")
                .accessibilityLabel("Delete environment")
                Spacer()
            }
            .buttonStyle(.borderless)
            .padding(6)
        }
    }

    @ViewBuilder
    private var detail: some View {
        if let index = selectedIndex {
            let environment = binding(for: store.environments.environments[index].id)
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 10) {
                    TextField("Name", text: environment.name)
                        .textFieldStyle(.roundedBorder)
                        .font(.system(size: 13, weight: .semibold))
                        .frame(maxWidth: 280)
                    Spacer()
                    if store.environments.activeID == environment.wrappedValue.id {
                        Label("Active", systemImage: "checkmark.circle.fill")
                            .font(.system(size: 12))
                            .foregroundStyle(.secondary)
                    } else {
                        Button("Use This Environment") { store.environments.activeID = environment.wrappedValue.id }
                            .controlSize(.small)
                    }
                }
                KeyValueEditor(
                    title: "Variables",
                    items: environment.variables,
                    note: "Secret-looking values are hidden until hovered",
                    masksSecrets: true
                )
            }
            .padding(14)
        } else {
            ContentUnavailableView {
                Label("No Environment Selected", systemImage: "square.stack.3d.up")
            } description: {
                Text("Create one for each place you send requests to, like Local, Staging and Production, with the same variable names.")
            } actions: {
                Button("New Environment") {
                    selectedID = store.environments.add(RequestEnvironment(name: "New Environment"))
                }
            }
        }
    }

    /// By id rather than array index, so a binding still held after a delete can't read past the end.
    private func binding(for id: UUID) -> Binding<RequestEnvironment> {
        Binding(
            get: { store.environments.environments.first { $0.id == id } ?? RequestEnvironment(id: id, name: "") },
            set: { newValue in
                if let index = store.environments.environments.firstIndex(where: { $0.id == id }) {
                    store.environments.environments[index] = newValue
                }
            }
        )
    }

    private func deleteSelected() {
        guard let id = selectedID else { return }
        let index = selectedIndex ?? 0
        store.environments.remove(id)
        let remaining = store.environments.environments
        selectedID = remaining.isEmpty ? nil : remaining[min(index, remaining.count - 1)].id
    }
}

/// Under the URL bar: variables this request uses that the active environment doesn't define.
struct UndefinedVariablesNotice: View {
    let names: [String]
    let environmentName: String?
    let onManage: () -> Void

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundStyle(.orange)
                .accessibilityHidden(true)
            Text(message)
                .lineLimit(1)
                .truncationMode(.tail)
            Button("Manage Environments…", action: onManage)
                .buttonStyle(.link)
        }
        .font(.system(size: 11))
        .foregroundStyle(.secondary)
    }

    private var message: String {
        let list = names.map { "{{\($0)}}" }.joined(separator: ", ")
        if let environmentName { return "Not defined in “\(environmentName)”: \(list)" }
        return "No environment selected for \(list)"
    }
}
